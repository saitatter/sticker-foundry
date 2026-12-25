import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sticker_foundry/core/api.dart';
import 'package:sticker_foundry/core/native_bridge.dart';
import 'package:sticker_foundry/ui/settings.dart';

import 'client_test.dart' show TestStore;

void main() {
  late List<String> requests;
  late TestStore store;
  String? role;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          NativeBridge.channel,
          (MethodCall _) async => null,
        );
    requests = [];
    store = TestStore()
      ..prefs = await SharedPreferences.getInstance()
      ..user = {'id': 'u', 'displayName': 'Ana', 'email': 'a@example.test'};
    store.api = FoundryApi(
      'http://example.test/api/',
      client: MockClient((request) async {
        final path = request.url.path.split('/api/').last;
        requests.add('${request.method} $path ${request.body}'.trim());
        return http.Response(
          path == 'teams' && role != null
              ? '[{"id":"t","name":"Crew","canManage":${role == 'OWNER'}}]'
              : path == 'teams' || path == 'packs' || path.endsWith('members')
              ? '[]'
              : '{}',
          200,
        );
      }),
    );
  });

  testWidgets('deleting an account needs the password and signs out', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsScreen(store: store)),
      ),
    );
    await tester.scrollUntilVisible(find.text('Delete account'), 200);
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    final submit = find.widgetWithText(FilledButton, 'Delete account');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.enterText(find.byType(TextFormField), 'secret');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(requests.first, 'POST auth/account/delete {"password":"secret"}');
    expect(store.user, isNull);
  });

  for (final (name, action, call) in [
    ('OWNER', 'Delete team', 'DELETE teams/t'),
    ('VIEWER', 'Leave team', 'POST teams/t/leave'),
  ]) {
    testWidgets('$action ends the membership of a $name', (tester) async {
      role = name;
      addTearDown(() => role = null);
      final router = GoRouter(
        initialLocation: '/team',
        routes: [
          GoRoute(
            path: '/team',
            builder: (_, _) => Scaffold(
              body: TeamScreen(store: store, id: 't'),
            ),
          ),
          GoRoute(
            path: '/app/settings/teams',
            builder: (_, _) => const Text('Teams'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(requests, contains(call));
      expect(find.text('Teams'), findsOneWidget);
    });
  }
}
