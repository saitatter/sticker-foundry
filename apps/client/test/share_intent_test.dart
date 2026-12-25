import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sticker_foundry/core/native_bridge.dart';
import 'package:sticker_foundry/core/store.dart';

import 'client_test.dart' show MemoryCache;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SharedMediaItem detects .wastickers archives and videos', () {
    final archive = SharedMediaItem.fromMap({
      'id': '1',
      'name': 'Pack.WASTICKERS',
      'mimeType': 'application/octet-stream',
      'size': 2048,
    });
    expect(archive.isWastickers, isTrue);
    expect(archive.isVideo, isFalse);

    final clip = SharedMediaItem.fromMap({
      'id': '2',
      'name': 'funny.mp4',
      'mimeType': 'video/mp4',
      'size': 4096,
    });
    expect(clip.isWastickers, isFalse);
    expect(clip.isVideo, isTrue);

    final photo = SharedMediaItem.fromMap({
      'id': '3',
      'name': 'cat.png',
      'mimeType': 'image/png',
      'size': 1024,
    });
    expect(photo.isWastickers, isFalse);
    expect(photo.isVideo, isFalse);
  });

  test('store consumes, reads, and clears Android shared items', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    var cleared = false;
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'consumeSharedItems':
              return [
                {
                  'id': 'item-1',
                  'name': 'shared.png',
                  'mimeType': 'image/png',
                  'size': 4,
                },
                {
                  'id': 'item-2',
                  'name': 'pack.wastickers',
                  'mimeType': 'application/octet-stream',
                  'size': 4,
                },
                {'skipped': true},
              ];
            case 'readSharedItem':
              expect((call.arguments as Map)['id'], 'item-1');
              return Uint8List.fromList([1, 2, 3, 4]);
            case 'clearSharedItems':
              cleared = true;
              return null;
            default:
              return null;
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeBridge.channel, null),
    );

    final store = FoundryStore(cache: MemoryCache());
    await store.checkSharedItems();
    expect(store.pendingShared.length, 2);
    expect(store.error, startsWith('1 shared file was skipped'));
    expect(store.pendingShared.first.name, 'shared.png');

    final data = await NativeBridge.readSharedItem('item-1');
    expect(data, Uint8List.fromList([1, 2, 3, 4]));

    await store.releaseSharedItem('item-2');
    expect(store.pendingShared.single.id, 'item-1');

    await store.clearSharedItems();
    expect(store.pendingShared, isEmpty);
    expect(cleared, isTrue);
    expect(
      calls,
      containsAll([
        'consumeSharedItems',
        'readSharedItem',
        'releaseSharedItem',
        'clearSharedItems',
      ]),
    );
  });
}
