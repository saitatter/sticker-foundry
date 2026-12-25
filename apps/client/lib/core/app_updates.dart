import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'native_bridge.dart';
import 'store_state.dart';

const _feed = String.fromEnvironment(
  'UPDATE_FEED',
  defaultValue:
      'https://api.github.com/repos/saitatter/sticker-foundry/releases/latest',
);

class AppUpdate {
  final String version, notes, url, sha256;
  final int size;
  const AppUpdate({
    required this.version,
    required this.notes,
    required this.url,
    required this.sha256,
    required this.size,
  });

  /// The signed Android app in [release], when it is newer than [installed].
  static AppUpdate? from(Json release, String installed) {
    final version = '${release['tag_name']}'.replaceFirst('v', '');
    if (!_newer(version, installed)) return null;
    for (final asset in objects(release['assets'])) {
      final digest = '${asset['digest']}';
      if (asset['name'] == 'sticker-foundry-android.apk' &&
          digest.startsWith('sha256:')) {
        return AppUpdate(
          version: version,
          notes: _plain('${release['body'] ?? ''}'),
          url: asset['browser_download_url'],
          sha256: digest.substring(7),
          size: asset['size'],
        );
      }
    }
    return null;
  }

  static bool _newer(String version, String installed) {
    List<int>? parts(String value) {
      final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(value);
      return match == null
          ? null
          : [for (var i = 1; i < 4; i++) int.parse(match[i]!)];
    }

    final a = parts(version), b = parts(installed);
    if (a == null || b == null) return false;
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  /// The change list as plain text, without the installation links after it.
  static String _plain(String body) => body
      .replaceAll('\r', '')
      .split('\n## Installing')
      .first
      .replaceFirst(RegExp(r'^## .*\n+'), '')
      .replaceAll(RegExp(r'^#+ ', multiLine: true), '')
      .replaceAll(RegExp(r'^[-*] ', multiLine: true), '• ')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'\*\*|`'), '')
      .trim();
}

/// Offers newer releases to Android installations that a release can replace.
mixin AppUpdates on StoreState {
  String? appVersion;
  AppUpdate? update;
  double? updateProgress;
  bool installing = false;

  bool get updatable => appVersion != null;
  bool get autoUpdate => prefs.getBool('updateCheck') ?? true;
  bool get updateBanner =>
      update != null && prefs.getString('updateSkipped') != update!.version;

  Future<void> startUpdates() async {
    if (!NativeBridge.android) return;
    try {
      appVersion = await NativeBridge.updatableVersion();
      if (!updatable) return;
      notifyListeners();
      if (autoUpdate) await checkForUpdate();
    } catch (_) {
      // The next start checks again.
    }
  }

  Future<void> setAutoUpdate(bool value) async {
    await prefs.setBool('updateCheck', value);
    notifyListeners();
  }

  Future<void> skipUpdate() async {
    await prefs.setString('updateSkipped', update!.version);
    notifyListeners();
  }

  Future<AppUpdate?> checkForUpdate() async {
    final response = await http
        .get(
          Uri.parse(_feed),
          headers: {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('Could not check for updates. Try again later.');
    }
    update = AppUpdate.from(
      object(jsonDecode(utf8.decode(response.bodyBytes))),
      appVersion!,
    );
    notifyListeners();
    return update;
  }

  /// Returns what the user still has to know, or null when nothing is left.
  Future<String?> installUpdate() async {
    final target = update!;
    installing = true;
    updateProgress = 0;
    notifyListeners();
    try {
      final outcome = await NativeBridge.installUpdate(
        target.url,
        target.sha256,
        target.size,
        onProgress: (value) {
          updateProgress = value;
          notifyListeners();
        },
      );
      return outcome == 'permission'
          ? 'Allow installs from Sticker Foundry in the Android settings, then come back and update again.'
          : null;
    } on PlatformException catch (e) {
      return e.message ?? 'The update could not be installed.';
    } finally {
      installing = false;
      updateProgress = null;
      notifyListeners();
    }
  }
}
