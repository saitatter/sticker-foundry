import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sticker_foundry/core/api.dart';

void main() {
  test('rate-limit responses preserve the server retry interval', () async {
    final api = FoundryApi(
      'http://example.test/api/',
      client: MockClient(
        (_) async => http.Response(
          '{"message":"Too many requests"}',
          429,
          headers: {'retry-after': '12'},
        ),
      ),
    );
    await expectLater(
      api.request('imports/inspect'),
      throwsA(
        isA<ApiError>().having(
          (e) => e.retryAfterSeconds,
          'retry interval',
          12,
        ),
      ),
    );
  });
  test(
    'network messages hide transport details and preserve server validation',
    () {
      final message = userMessage(
        http.ClientException('SocketException at http://internal.test/api'),
      );
      expect(
        message,
        'Cannot reach the server. Check your connection and try again.',
      );
      expect(
        userMessage(ApiError(400, 'Choose an animated GIF')),
        'Choose an animated GIF',
      );
      expect(
        userMessage(TimeoutException('private transport detail')),
        'The server took too long to respond. Try again.',
      );
    },
  );
  test('request timeout includes a stalled response body', () async {
    final body = StreamController<List<int>>();
    final api = FoundryApi(
      'https://example.test/api/',
      client: MockClient.streaming(
        (_, _) async => http.StreamedResponse(body.stream, 200),
      ),
    );
    await expectLater(
      api.request('instance', timeout: const Duration(milliseconds: 20)),
      throwsA(isA<TimeoutException>()),
    );
    await body.close();
  });
  test('server addresses preserve prefixes and reject credentials', () {
    expect(normalizeServer('localhost:8080'), 'http://localhost:8080/api/');
    expect(
      normalizeServer('https://example.test/foundry/api/'),
      'https://example.test/foundry/api/',
    );
    for (final address in [
      'https://user:secret@example.test',
      'https://example.test/?token=1',
      'file:///tmp',
    ]) {
      expect(() => normalizeServer(address), throwsFormatException);
    }
  });
  test(
    'concurrent expired requests rotate once and replay their bodies',
    () async {
      var refreshes = 0;
      final writes = <String>[];
      final api =
          FoundryApi(
              'https://example.test/api/',
              client: MockClient((request) async {
                if (request.url.path.endsWith('/auth/refresh')) {
                  refreshes++;
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                  return http.Response(
                    jsonEncode({
                      'accessToken': 'new-access',
                      'refreshToken': 'new-refresh',
                      'user': {'id': 'u'},
                    }),
                    200,
                  );
                }
                if (request.headers['Authorization'] != 'Bearer new-access') {
                  return http.Response('{}', 401);
                }
                writes.add(request.body);
                return http.Response('{"ok":true}', 200);
              }),
            )
            ..accessToken = 'expired'
            ..refreshToken = 'old-refresh';
      await Future.wait([
        api.request('packs/a', method: 'PATCH', data: {'name': 'First'}),
        api.request('packs/b', method: 'PATCH', data: {'name': 'Second'}),
      ]);
      expect(refreshes, 1);
      expect(api.refreshToken, 'new-refresh');
      expect(
        writes.map(jsonDecode),
        containsAll([
          {'name': 'First'},
          {'name': 'Second'},
        ]),
      );
    },
  );
  test('validation errors retain server messages', () async {
    final api = FoundryApi(
      'https://example.test/api/',
      client: MockClient(
        (_) async =>
            http.Response('{"message":["Too large","Invalid type"]}', 400),
      ),
    );
    await expectLater(
      api.request('packs'),
      throwsA(
        isA<ApiError>().having(
          (e) => e.message,
          'message',
          'Too large\nInvalid type',
        ),
      ),
    );
  });

  test('a browser tab retries a refresh that another tab overtook', () async {
    var calls = 0;
    final api = FoundryApi(
      'http://server/api/',
      cookieSession: true,
      client: MockClient((_) async {
        calls++;
        return calls == 1
            ? http.Response('{"message":"expired"}', 401)
            : http.Response('{"accessToken":"next","user":{}}', 201);
      }),
    );
    await api.refresh();
    expect(api.accessToken, 'next');
    expect(calls, 2);
  });
}
