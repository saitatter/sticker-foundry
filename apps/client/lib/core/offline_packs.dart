import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'native_bridge.dart';
import 'store_state.dart';

/// Browsers cache images by address, so the address changes with the image.
String stickerPath(Json pack, Json sticker, {bool public = false}) =>
    '${public ? 'public/' : ''}packs/${pack['id']}/stickers/${sticker['id']}/file?v=${sticker['sha256']}';

/// Downloaded packs and the images shown from them or from the server.
mixin OfflinePacks on StoreState {
  Map<String, Json> cached = {};
  final Map<String, Uint8List> images = {};
  final Map<String, Future<Uint8List?>> covers = {};

  Future<Json> pack(String id) async {
    if (offline && cached.containsKey(id)) {
      // The download opens at once; screens reload if the server answers.
      unawaited(reconnect());
      return cached[id]!;
    }
    try {
      final value = object(await api.request('packs/$id'));
      unawaited(reconnect());
      return value;
    } on ApiError catch (e) {
      if (e.status == 403 || e.status == 404) await removeCachedPack(id);
      rethrow;
    } catch (_) {
      if (cached.containsKey(id)) {
        offline = true;
        changed();
        return cached[id]!;
      }
      rethrow;
    }
  }

  Future<void> _cacheQueue = Future<void>.value();
  int _cacheGeneration = 0;

  Future<void> clearCache() async {
    _cacheGeneration++;
    final pending = _cacheQueue;
    final clear = pending.then((_) => _clearCache());
    _cacheQueue = clear.catchError((Object _) {});
    await clear;
  }

  Future<void> _clearCache() async {
    covers.clear();
    cached.clear();
    images.clear();
    await cache.clear();
    await NativeBridge.clear();
    notifyListeners();
  }

  Future<void> _index() => cache.write(
    'index.json',
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({'owner': scope, 'packs': cached.values.toList()}),
      ),
    ),
  );

  Future<void> removeCachedPack(String id) async {
    final old = cached.remove(id);
    await NativeBridge.removePack(id);
    if (old != null) {
      for (final name in (old['_assets'] as List? ?? [])) {
        await cache.remove('${old['_assetRoot']}/$name');
      }
    }
    images.clear();
    covers.clear();
    await _index();
  }

  Future<void> sync({String? id, bool refreshLibrary = true}) {
    final owner = scope, generation = _cacheGeneration;
    final result = _cacheQueue.then((_) async {
      if (owner != scope || generation != _cacheGeneration) return;
      await _sync(id: id, owner: owner, generation: generation);
      if (refreshLibrary && owner == scope && generation == _cacheGeneration) {
        await refresh();
      }
    });
    _cacheQueue = result.catchError((Object _) {});
    return result;
  }

  Future<void> _sync({
    String? id,
    required String owner,
    required int generation,
  }) async {
    bool current() => owner == scope && generation == _cacheGeneration;
    final remote = objects(object(await api.request('sync/packs'))['packs']);
    if (!current()) return;
    final allowed = remote
        .where((p) => p['canExport'] == true)
        .map((p) => p['id'])
        .toSet();
    for (final stale
        in cached.keys.where((key) => !allowed.contains(key)).toList()) {
      if (!current()) return;
      await removeCachedPack(stale);
    }
    for (final item in remote.where(
      (p) => p['canExport'] == true && (id == null || p['id'] == id),
    )) {
      if (!current()) return;
      final key = item['id'] as String;
      if (cached[key]?['_syncHash'] == item['syncHash']) continue;
      final zip =
          await api.request('packs/$key/export', raw: true) as Uint8List;
      final archive = ZipDecoder().decodeBytes(zip);
      final detail = object(await api.request('packs/$key'));
      if (!current()) return;
      final old = cached[key];
      // Publish the index only after the complete revision and native import succeed.
      final root = '$key/revision-${DateTime.now().microsecondsSinceEpoch}';
      final assetNames = <String>[];
      try {
        for (final file in archive.files.where((f) => f.isFile)) {
          if (file.name.startsWith('/') ||
              file.name.contains('..') ||
              file.name.contains('\\')) {
            throw const FormatException('Unsafe export archive');
          }
          if (!current()) return;
          assetNames.add(file.name);
          await cache.write(
            '$root/${file.name}',
            Uint8List.fromList(file.content),
          );
        }
        detail['_assets'] = assetNames;
        detail['_assetRoot'] = root;
        detail['_syncHash'] = item['syncHash'];
        if (!current()) return;
        await NativeBridge.installPack({...detail, ...item}, zip);
        if (!current()) return;
        cached[key] = detail;
        try {
          await _index();
        } catch (_) {
          if (old == null) {
            cached.remove(key);
          } else {
            cached[key] = old;
          }
          rethrow;
        }
        if (old != null) {
          for (final name in (old['_assets'] as List? ?? [])) {
            await cache.remove('${old['_assetRoot']}/$name');
          }
        }
      } finally {
        if (cached[key]?['_assetRoot'] != root) {
          for (final name in assetNames) {
            await cache.remove('$root/$name');
          }
        }
      }
    }
    if (!current()) return;
    images.clear();
    covers.clear();
    notifyListeners();
  }

  Future<void> afterPackMutation(String id) async {
    images.clear();
    covers.clear();
    await refresh();
    // A failed background download must not make a successful edit look unsaved.
    if (NativeBridge.android || cached.containsKey(id)) {
      try {
        await sync(id: id, refreshLibrary: false);
      } catch (e) {
        notice =
            'Saved online. Refresh the offline download. ${userMessage(e)}';
      }
    }
  }

  Future<Uint8List?> sticker(Json pack, Json sticker) async {
    final key = '${pack['id']}/${sticker['fileName']}';
    final imageKey = '$key/${pack['imageDataVersion']}/${sticker['sha256']}';
    if (images.containsKey(imageKey)) return images[imageKey];
    if (cached[pack['id']]?['imageDataVersion'] == pack['imageDataVersion']) {
      final bytes = await cache.read(
        '${cached[pack['id']]?['_assetRoot']}/${sticker['fileName']}',
      );
      if (bytes != null) {
        images[imageKey] = bytes;
        return bytes;
      }
    }
    if (offline) {
      return cache.read(
        '${cached[pack['id']]?['_assetRoot']}/${sticker['fileName']}',
      );
    }
    final bytes =
        await api.request(stickerPath(pack, sticker), raw: true) as Uint8List;
    images[imageKey] = bytes;
    return bytes;
  }

  Future<Uint8List?> cover(Json pack, {bool public = false}) {
    if (pack['stickerCount'] == 0) return Future.value(null);
    final key = '${pack['id']}/${pack['imageDataVersion']}/$public/$offline';
    return covers.putIfAbsent(key, () => _cover(pack, public: public));
  }

  Future<Uint8List?> _cover(Json pack, {bool public = false}) async {
    final key = '${pack['id']}/${pack['imageDataVersion']}/cover/$public';
    if (images.containsKey(key)) return images[key];
    if (!public &&
        cached[pack['id']]?['imageDataVersion'] == pack['imageDataVersion']) {
      final bytes = await cache.read(
        '${cached[pack['id']]?['_assetRoot']}/tray_icon.webp',
      );
      if (bytes != null) return images[key] = bytes;
    }
    if (offline) return null;
    try {
      final bytes = await api.request(
        '${public ? 'public/' : ''}packs/${pack['id']}/tray-icon?v=${pack['imageDataVersion']}',
        auth: !public,
        raw: true,
      ) as Uint8List;
      return images[key] = bytes;
    } catch (_) {
      return null;
    }
  }
}
