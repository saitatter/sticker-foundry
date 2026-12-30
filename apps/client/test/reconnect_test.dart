import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sticker_foundry/core/api.dart';
import 'package:sticker_foundry/ui/pack.dart';

import 'client_test.dart' show TestStore;

const downloaded = {
  'id': 'p',
  'name': 'Downloaded',
  'publisher': 'Person',
  'canEdit': true,
  'canManage': true,
  'stickers': <dynamic>[],
  'stickerCount': 0,
};

void main() {
  late bool reachable;
  late TestStore store;

  setUp(() {
    reachable = false;
    store = TestStore()
      ..user = {'id': 'user'}
      ..offline = true
      ..cached['p'] = downloaded
      ..api = FoundryApi(
        'http://example.test/api/',
        client: MockClient((request) async {
          if (!reachable) throw http.ClientException('Unreachable');
          return http.Response(
            request.url.path.endsWith('/packs/p')
                ? '{"id":"p","name":"Current","publisher":"Person",'
                      '"canEdit":true,"canManage":true,"stickers":[]}'
                : '[]',
            200,
          );
        }),
      );
  });

  test(
    'reconnecting leaves offline mode only when the server answers',
    () async {
      await store.reconnect();
      expect(store.offline, isTrue);
      reachable = true;
      await store.reconnect();
      expect(store.offline, isFalse);
    },
  );

  testWidgets('an open pack can be edited again after Retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PackScreen(store: store, id: 'p'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Downloaded'), findsWidgets);
    reachable = true;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await tester.pumpAndSettle();
    expect(store.offline, isFalse);
    expect(find.widgetWithText(TextButton, 'Retry'), findsNothing);
    expect(find.text('Current'), findsWidgets);
  });
}
