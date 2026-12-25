import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sticker_foundry/core/api.dart';

import 'client_test.dart' show TestStore;

TestStore storeWith(Future<http.Response> Function(http.Request) handler) =>
    TestStore()
      ..user = {'id': 'user'}
      ..api = FoundryApi(
        'http://example.test/api/',
        client: MockClient(handler),
      );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('image addresses change when the image changes', () async {
    final requests = <String>[];
    final store = storeWith((request) async {
      requests.add('${request.url}'.split('/api/').last);
      return http.Response.bytes([1], 200);
    });
    final pack = {'id': 'p', 'imageDataVersion': '4', 'stickerCount': 1};
    await store.sticker(pack, {'id': 's', 'sha256': 'old', 'fileName': 'a'});
    await store.sticker(pack, {'id': 's', 'sha256': 'new', 'fileName': 'a'});
    await store.cover(pack);
    await store.cover(pack, public: true);
    expect(requests, [
      'packs/p/stickers/s/file?v=old',
      'packs/p/stickers/s/file?v=new',
      'packs/p/tray-icon?v=4',
      'public/packs/p/tray-icon?v=4',
    ]);
  });
}
