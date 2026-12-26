import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'app_updates.dart';
import 'cache.dart';
import 'native_bridge.dart';
import 'offline_packs.dart';
import 'server_jobs.dart';
import 'store_state.dart';
import '../media/photo_selection.dart';

export 'offline_packs.dart' show stickerPath;

class FoundryStore extends StoreState
    with OfflinePacks, ServerJobs, AppUpdates {
  @override
  final Duration jobPollInterval;
  final secure = const FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  RecoveredPhoto? recoveredPhoto;
  List<SharedMediaItem> pendingShared = [];
  String? pendingSharePackId;
  String instanceName = 'Sticker Foundry';
  FoundryStore({
    AssetCache? cache,
    this.jobPollInterval = const Duration(seconds: 1),
  }) : super(cache ?? createCache());
  bool get admin => user?['isAdmin'] == true;
  Iterable<Json> get library => offline ? cached.values : packs;

  Future<void> initialize() async {
    prefs = await SharedPreferences.getInstance();
    dark = prefs.getBool('dark') ?? false;
    final configured = const String.fromEnvironment('API_BASE_URL');
    final defaultUrl = kIsWeb
        ? Uri.base.resolve('/api/').toString()
        : 'http://127.0.0.1:8080/api/';
    api = FoundryApi(
      normalizeServer(
        prefs.getString('server') ??
            (configured.isEmpty ? defaultUrl : configured),
      ),
    );
    api.onRefresh = (data) async {
      user = object(data['user']);
      await persist();
    };
    try {
      Json? session;
      if (!kIsWeb) {
        final stored = await secure.read(key: 'session');
        if (stored != null) session = object(jsonDecode(stored));
      } else {
        final saved = prefs.getString('profile');
        if (saved != null) session = object(jsonDecode(saved));
      }
      if (session != null && session['server'] == api.baseUrl) {
        user = object(session['user']);
        api.accessToken = session['accessToken'];
        api.refreshToken = session['refreshToken'];
      }
      final index = await cache.read('index.json');
      if (index != null) {
        final saved = object(jsonDecode(utf8.decode(index)));
        if (saved['owner'] == scope) {
          cached = objects(saved['packs'])
              .asMap()
              .map((_, p) => MapEntry(p['id'] as String, p));
        } else {
          await clearCache();
        }
      }
      if (user != null || kIsWeb) {
        try {
          const startupTimeout = Duration(seconds: 5);
          if (kIsWeb || api.accessToken == null) {
            await api.refresh(timeout: startupTimeout);
          }
          user = object(await api.request('auth/me', timeout: startupTimeout));
          await persist();
          await refresh(timeout: startupTimeout);
        } on ApiError catch (e) {
          if (e.status == 401 || e.status == 403) {
            await signOut();
          } else {
            offline = true;
          }
        } catch (_) {
          offline = user != null;
        }
      }
      if (!offline) {
        try {
          final instance = object(
            await api.request(
              'instance',
              auth: false,
              timeout: const Duration(seconds: 5),
            ),
          );
          instanceName = instance['instanceName'] ?? instanceName;
        } catch (_) {}
      }
    } catch (e) {
      error = 'Could not restore your session. Sign in again.';
    }
    recoveredPhoto = await PhotoSelection.recover(
      prefs,
      user == null ? null : scope,
    );
    NativeBridge.listenSharedItems(checkSharedItems);
    await checkSharedItems();
    initialized = true;
    notifyListeners();
    unawaited(startUpdates());
  }

  Future<void> checkSharedItems() async {
    try {
      final incoming = await NativeBridge.consumeSharedItems();
      if (incoming.skipped > 0) {
        error =
            '${incoming.skipped} shared ${incoming.skipped == 1 ? 'file was' : 'files were'} skipped. Share images up to 10 MB, or videos and .wastickers packs up to 20 MB.';
      } else if (incoming.items.isEmpty) {
        return;
      }
      pendingShared = [...pendingShared, ...incoming.items];
      notifyListeners();
    } catch (_) {}
  }

  /// Forgets one shared file once it was saved or the user passed on it.
  Future<void> releaseSharedItem(String id) async {
    pendingShared = pendingShared.where((item) => item.id != id).toList();
    notifyListeners();
    try {
      await NativeBridge.releaseSharedItem(id);
    } catch (_) {}
  }

  Future<void> clearSharedItems() async {
    final hadShared = pendingShared.isNotEmpty || pendingSharePackId != null;
    pendingShared = [];
    pendingSharePackId = null;
    if (hadShared) {
      try {
        await NativeBridge.clearSharedItems();
      } catch (_) {}
      notifyListeners();
    }
  }

  Future<void> persist() async {
    if (user == null) return;
    await prefs.setString('server', api.baseUrl);
    final data = {
      'server': api.baseUrl,
      'user': user,
      if (!kIsWeb) 'accessToken': api.accessToken,
      if (!kIsWeb) 'refreshToken': api.refreshToken,
    };
    if (kIsWeb) {
      await prefs.setString('profile', jsonEncode(data));
    } else {
      await secure.write(key: 'session', value: jsonEncode(data));
    }
  }

  Future<void> authenticate(
    String email,
    String password, {
    String? name,
    String? invite,
  }) async {
    final data = object(
      await api.request(
        name == null ? 'auth/login' : 'auth/register',
        method: 'POST',
        auth: false,
        data: {
          'email': email.trim(),
          'password': password,
          'displayName': ?name,
          if (invite != null && invite.isNotEmpty) 'inviteCode': invite,
        },
      ),
    );
    if (user?['id'] != object(data['user'])['id']) {
      await clearPhotoRecovery();
      await clearCache();
    }
    api.accessToken = data['accessToken'];
    api.refreshToken = kIsWeb ? null : data['refreshToken'];
    user = object(data['user']);
    offline = false;
    await persist();
    await refresh();
  }

  Future<void> signOut() async {
    final refreshToken = api.refreshToken;
    await clearPhotoRecovery();
    await clearSharedItems();
    api.accessToken = null;
    api.refreshToken = null;
    user = null;
    packs = [];
    teams = [];
    jobs = [];
    publicPacks = [];
    offline = false;
    await prefs.remove('profile');
    if (!kIsWeb) await secure.delete(key: 'session');
    await clearCache();
    notifyListeners();
    // This device is signed out even when the server cannot be told.
    try {
      await api.request(
        'auth/logout',
        method: 'POST',
        auth: false,
        data: kIsWeb ? {} : {'refreshToken': refreshToken},
        timeout: const Duration(seconds: 5),
      );
    } catch (_) {}
  }

  Future<void> clearPhotoRecovery() async {
    recoveredPhoto = null;
    await prefs.remove(PhotoSelection.pendingKey);
    notifyListeners();
  }

  Future<void> server(String value) async {
    final url = normalizeServer(value);
    if (api.baseUrl != url) {
      await signOut();
      api.baseUrl = url;
      await prefs.setString('server', url);
    }
  }

  Future<void> theme(bool value) async {
    dark = value;
    await prefs.setBool('dark', value);
    notifyListeners();
  }

  @override
  Future<void> refresh({Duration timeout = const Duration(seconds: 90)}) async {
    final owner = scope;
    final freshPacks = objects(await api.request('packs', timeout: timeout));
    if (scope != owner) return;
    final freshTeams = objects(await api.request('teams', timeout: timeout));
    if (scope != owner) return;
    packs = freshPacks;
    teams = freshTeams;
    offline = false;
    notifyListeners();
  }

  Future<void>? _reconnecting;

  @override
  Future<void> reconnect() {
    if (!offline || user == null) return Future.value();
    return _reconnecting ??= _reconnect().whenComplete(
      () => _reconnecting = null,
    );
  }

  Future<void> _reconnect() async {
    try {
      await refresh(timeout: const Duration(seconds: 5));
    } on ApiError catch (e) {
      if (e.status == 401) await signOut();
    } catch (_) {}
  }

  static const discoverPageSize = 60;
  bool morePublicPacks = false;
  int _discovery = 0;

  /// Loads public packs, or adds the next page of the same search with [more].
  Future<void> discover({
    String query = '',
    String show = 'all',
    String sort = 'updated',
    bool more = false,
  }) async {
    final request = ++_discovery;
    final previous = more ? publicPacks : <Json>[];
    // One pack beyond the page tells whether another page follows.
    final uri = Uri(
      path: 'public/packs',
      queryParameters: {
        if (query.trim().isNotEmpty) 'q': query.trim(),
        'show': show,
        'sort': sort,
        'limit': '${discoverPageSize + 1}',
        'offset': '${previous.length}',
      },
    );
    final rows = objects(await api.request('$uri', auth: false));
    if (request != _discovery) return;
    final known = previous.map((pack) => pack['id']).toSet();
    morePublicPacks = rows.length > discoverPageSize;
    publicPacks = [
      ...previous,
      ...rows
          .take(discoverPageSize)
          .where((pack) => !known.contains(pack['id'])),
    ];
    notifyListeners();
  }

  int _operations = 0;
  Future<void> run(Future<void> Function() action, {String? success}) async {
    error = null;
    notice = null;
    _operations++;
    busy = true;
    notifyListeners();
    try {
      await action();
      notice = success ?? notice;
    } catch (e) {
      if (e is ApiError && e.status == 401) {
        await signOut();
      }
      error = userMessage(e);
    } finally {
      busy = --_operations > 0;
      notifyListeners();
    }
  }
}
