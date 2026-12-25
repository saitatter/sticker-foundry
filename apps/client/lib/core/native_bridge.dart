import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SharedMediaItem {
  final String id, name, mimeType;
  final int size;
  const SharedMediaItem({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.size,
  });
  bool get isWastickers => name.toLowerCase().endsWith('.wastickers');
  bool get isVideo {
    final lower = name.toLowerCase();
    return mimeType.startsWith('video/') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.mkv');
  }

  factory SharedMediaItem.fromMap(Map<Object?, Object?> raw) => SharedMediaItem(
    id: '${raw['id'] ?? ''}',
    name: '${raw['name'] ?? 'shared.png'}',
    mimeType: '${raw['mimeType'] ?? 'application/octet-stream'}',
    size: (raw['size'] as num?)?.toInt() ?? 0,
  );
}

class NativeBridge {
  static Future<void> removePack(String id) async {
    if (android) await channel.invokeMethod('removePack', {'id': id});
  }

  static const channel = MethodChannel('com.stickerfoundry.app/native');
  static bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void Function(double)? _onUpdateProgress;

  static void listenSharedItems(Future<void> Function() onAvailable) {
    if (!android) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedItemsAvailable') {
        await onAvailable();
      } else if (call.method == 'updateProgress') {
        _onUpdateProgress?.call(call.arguments as double);
      }
    });
  }

  /// The installed version, or null when a release cannot replace this build.
  static Future<String?> updatableVersion() async {
    final info = await channel.invokeMapMethod<String, Object?>('appVersion');
    return info?['updatable'] == true ? info!['version'] as String : null;
  }

  /// Ends with `installed`, `cancelled` or `permission`.
  static Future<String?> installUpdate(
    String url,
    String sha256,
    int size, {
    required void Function(double) onProgress,
  }) async {
    _onUpdateProgress = onProgress;
    try {
      return await channel.invokeMethod<String>('installUpdate', {
        'url': url,
        'sha256': sha256,
        'size': size,
      });
    } finally {
      _onUpdateProgress = null;
    }
  }

  static Future<void> cancelUpdate() => channel.invokeMethod('cancelUpdate');

  static Future<({List<SharedMediaItem> items, int skipped})>
  consumeSharedItems() async {
    final raw = android
        ? await channel.invokeListMethod<Map<Object?, Object?>>(
                'consumeSharedItems',
              ) ??
              const <Map<Object?, Object?>>[]
        : const <Map<Object?, Object?>>[];
    final items = raw
        .where((entry) => entry['skipped'] != true)
        .map(SharedMediaItem.fromMap)
        .toList();
    return (items: items, skipped: raw.length - items.length);
  }

  static Future<Uint8List> readSharedItem(String id) async {
    if (!android) {
      throw StateError('Shared items are only available on Android.');
    }
    final bytes = await channel.invokeMethod<Uint8List>('readSharedItem', {
      'id': id,
    });
    if (bytes == null) {
      throw StateError('Shared file is no longer available.');
    }
    return bytes;
  }

  static Future<void> releaseSharedItem(String id) async {
    if (android) await channel.invokeMethod('releaseSharedItem', {'id': id});
  }

  static Future<void> clearSharedItems() async {
    if (android) await channel.invokeMethod('clearSharedItems');
  }

  static Future<void> installPack(
    Map<String, dynamic> pack,
    Uint8List zip,
  ) async {
    if (android) {
      await channel.invokeMethod('installPack', {'pack': pack, 'zip': zip});
    }
  }

  static Future<void> clear() async {
    if (android) await channel.invokeMethod('clearCache');
  }

  static Future<bool> added(String id, {bool business = false}) async =>
      android &&
      (await channel.invokeMethod<bool>('isPackAdded', {
            'id': id,
            'business': business,
          }) ??
          false);
  static Future<String> importPack(String id, {bool business = false}) async {
    if (!android) {
      throw StateError(
        'WhatsApp sticker import is available on Android. Export the pack on this device.',
      );
    }
    return await channel.invokeMethod<String>('importPack', {
          'id': id,
          'business': business,
        }) ??
        'Import cancelled';
  }

  static Future<void> openWhatsApp({bool business = false}) async {
    if (android) {
      await channel.invokeMethod('openWhatsApp', {'business': business});
    }
  }
}
