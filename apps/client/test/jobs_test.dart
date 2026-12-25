import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sticker_foundry/core/api.dart';
import 'package:sticker_foundry/core/store.dart';

import 'client_test.dart' show MemoryCache;

FoundryStore storeWith(Future<http.Response> Function(http.Request) handler) =>
    FoundryStore(cache: MemoryCache(), jobPollInterval: Duration.zero)
      ..user = {'id': 'user'}
      ..api = FoundryApi(
        'http://example.test/api/',
        client: MockClient(handler),
      );

http.Response job(String status) =>
    http.Response(jsonEncode({'id': 'job', 'status': status}), 200);

void main() {
  test('a job survives short connection problems', () async {
    var polls = 0;
    final store = storeWith(
      (_) async => switch (++polls) {
        1 => job('PROCESSING'),
        2 => throw http.ClientException('Connection reset'),
        3 => http.Response('{"message":"Restarting"}', 503),
        _ => job('COMPLETED'),
      },
    );
    final result = await store.track({'id': 'job', 'status': 'QUEUED'}, 'pack');
    expect(result['status'], 'COMPLETED');
    expect(store.jobs.single['packId'], 'pack');
    expect(polls, 4);
  });

  test('a job wait ends when the server stays away or refuses', () async {
    var polls = 0;
    final away = storeWith((_) async {
      polls++;
      throw http.ClientException('Unreachable');
    });
    final queued = {'id': 'job', 'status': 'QUEUED'};
    await expectLater(
      away.finishJob(queued),
      throwsA(isA<http.ClientException>()),
    );
    expect(polls, 5);
    final gone = storeWith((_) async => http.Response('{}', 404));
    await expectLater(gone.finishJob(queued), throwsA(isA<ApiError>()));
  });

  test('a cutout preview waits for the worker and lists no job', () async {
    final requests = <String>[];
    final store = storeWith((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'POST') return job('QUEUED');
      if (request.url.path.endsWith('/file')) {
        return http.Response.bytes([1, 2, 3], 200);
      }
      return job('COMPLETED');
    });
    final result = await store.cutout(Uint8List.fromList([9]), 'a.png', {
      'backgroundRemovalMode': 'ai',
    });
    expect(result, [1, 2, 3]);
    expect(requests, [
      'POST /api/imports/cutout/jobs',
      'GET /api/jobs/job',
      'GET /api/imports/cutout/jobs/job/file',
    ]);
    expect(store.jobs, isEmpty);
  });
}
