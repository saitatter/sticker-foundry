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
  test('an upload reloads the library once', () async {
    final requests = <String>[];
    final store = storeWith((request) async {
      final path = request.url.path.split('/api/').last;
      requests.add(path);
      return http.Response(switch (path) {
        'packs/p' => '{"id":"p","imageDataVersion":"1"}',
        'packs/p/stickers/jobs' => '{"id":"job","status":"COMPLETED"}',
        'sync/packs' => '{"packs":[{"id":"p","canExport":false}]}',
        _ => '[]',
      }, 200);
    });
    store.cached['p'] = {'id': 'p'};
    await store.upload('p', Uint8List(1), 'a.png', {});
    expect(requests.where((path) => path == 'packs'), hasLength(1));
    expect(requests.where((path) => path == 'teams'), hasLength(1));
    expect(requests, contains('sync/packs'));
  });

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
