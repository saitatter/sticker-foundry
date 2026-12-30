import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sticker_foundry/core/app_updates.dart';
import 'package:sticker_foundry/core/native_bridge.dart';
import 'package:sticker_foundry/core/store.dart';
import 'package:sticker_foundry/ui/app_update.dart';

import 'client_test.dart' show MemoryCache;

Map<String, dynamic> release({
  String tag = 'v2.2.0',
  String asset = 'sticker-foundry-android.apk',
  String? digest = 'sha256:abc',
}) => {
  'tag_name': tag,
  'body': '## Changes since last release\n\n### Features\n\n- **New:** see [docs](https://example.test).\n\n## Installing & Updating\n\nLinks',
  'assets': [
    {'name': 'sticker-foundry-linux.tar.gz', 'digest': 'sha256:def'},
    {
      'name': asset,
      'digest': digest,
      'size': 2097152,
      'browser_download_url': 'https://example.test/app.apk',
    },
  ],
};

Future<FoundryStore> updatableStore(
  Future<Object?> Function(MethodCall) native, {
  Map<String, Object> saved = const {},
}) async {
  SharedPreferences.setMockInitialValues(saved);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(NativeBridge.channel, native);
  final store = FoundryStore(cache: MemoryCache());
  store.prefs = await SharedPreferences.getInstance();
  return store;
}

Future<Object?> releaseBuild(MethodCall call) async =>
    call.method == 'appVersion'
    ? {'version': '2.1.0', 'updatable': true}
    : null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a newer signed Android app is an update', () {
    final update = AppUpdate.from(release(), '2.1.0')!;
    expect(update.version, '2.2.0');
    expect(update.sha256, 'abc');
    expect(update.notes, 'Features\n\n• New: see docs.');
    expect(AppUpdate.from(release(tag: 'v2.10.0'), '2.9.9'), isNotNull);
    expect(AppUpdate.from(release(), '2.2.0'), isNull);
    expect(AppUpdate.from(release(), '3.0.0'), isNull);
    expect(AppUpdate.from(release(tag: 'nightly'), '2.1.0'), isNull);
    expect(AppUpdate.from(release(digest: null), '2.1.0'), isNull);
    expect(
      AppUpdate.from(
        release(asset: 'sticker-foundry-android-debug.apk'),
        '2.1.0',
      ),
      isNull,
    );
  });

  test('checks on start unless it is off or the build cannot update', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var requests = 0;
    await http.runWithClient(
      () async {
        final store = await updatableStore(releaseBuild);
        await store.startUpdates();
        expect(store.updateBanner, isTrue);
        await store.skipUpdate();
        expect(store.updateBanner, isFalse);
        expect(store.update, isNotNull);

        final off = await updatableStore(
          releaseBuild,
          saved: {'updateCheck': false},
        );
        await off.startUpdates();
        expect(off.updatable, isTrue);
        expect(off.update, isNull);

        final debug = await updatableStore(
          (_) async => {'version': '2.1.0', 'updatable': false},
        );
        await debug.startUpdates();
        expect(debug.updatable, isFalse);
      },
      () => MockClient((_) async {
        requests++;
        return http.Response(jsonEncode(release()), 200);
      }),
    );
    expect(requests, 1);
  });

  testWidgets('shows progress, a refusal and a missing permission', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final answers = [
      Completer<Object?>(),
      Completer<Object?>()..complete('permission'),
    ];
    var next = 0;
    final store = await updatableStore(
      (call) => call.method == 'installUpdate'
          ? answers[next++].future
          : releaseBuild(call),
    );
    store.update = AppUpdate.from(release(), '2.1.0');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppUpdate(context, store),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 MB'), findsOneWidget);

    await tester.tap(find.text('Update'));
    await tester.pump();
    expect(find.text('Downloading 0%'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    answers[0].completeError(
      PlatformException(code: 'UPDATE', message: 'The download is incomplete'),
    );
    await tester.pumpAndSettle();
    expect(find.text('The download is incomplete'), findsOneWidget);

    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow installs'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
