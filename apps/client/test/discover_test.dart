import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sticker_foundry/core/api.dart';
import 'package:sticker_foundry/ui/app.dart';

import 'client_test.dart' show TestStore;

void main() {
  testWidgets('discovery searches on the server and loads more packs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <Map<String, String>>[];
    final store = TestStore()..initialized = true;
    store.api = FoundryApi(
      'http://example.test/api/',
      client: MockClient((request) async {
        final params = request.url.queryParameters;
        if (!request.url.path.endsWith('public/packs')) {
          return http.Response('', 404);
        }
        requests.add(params);
        final start = int.parse(params['offset']!);
        final limit = int.parse(params['limit']!);
        final total = params['q'] == 'cat' ? 1 : 70;
        return http.Response(
          jsonEncode([
            for (var i = start; i < total && i < start + limit; i++)
              {
                'id': '$i',
                'name': '${params['q'] ?? 'Pack'} $i',
                'publisher': 'QA',
                'stickerCount': 0,
              },
          ]),
          200,
        );
      }),
    );
    final router = createFoundryRouter(store, initialLocation: '/discover');
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(store.publicPacks, hasLength(60));
    final more = find.text('Load more packs');
    await tester.scrollUntilVisible(
      more,
      800,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(requests.last['offset'], '60');
    expect(store.publicPacks, hasLength(70));
    expect(more, findsNothing);

    await tester.enterText(find.byType(TextField), 'cat');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(requests.last, containsPair('q', 'cat'));
    expect(requests.last['offset'], '0');
    expect(find.text('cat 0'), findsOneWidget);
  });
}
