import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'offline_packs.dart';
import 'store_state.dart';

/// Work the server does in the background, and the uploads that wait for it.
mixin ServerJobs on StoreState, OfflinePacks {
  Duration get jobPollInterval;

  Future<Json> track(Json job, String packId) async {
    var current = {...job, 'packId': packId};
    void update() {
      jobs = [...jobs.where((j) => j['id'] != current['id']), current];
      notifyListeners();
    }

    update();
    return finishJob(
      job,
      onChange: (value) {
        current = {...value, 'packId': packId};
        update();
      },
    );
  }

  /// Waits until the server finishes [job]. Short connection problems do not
  /// stop the job, so they do not end the wait either.
  Future<Json> finishJob(Json job, {void Function(Json)? onChange}) async {
    final owner = scope;
    var current = job, failures = 0;
    while (['QUEUED', 'PROCESSING'].contains(current['status'])) {
      await Future<void>.delayed(jobPollInterval);
      if (scope != owner || user == null) throw StateError('Session changed');
      try {
        current = object(await api.request('jobs/${job['id']}'));
        failures = 0;
      } catch (e) {
        final temporary = e is ApiError
            ? e.status == 429 || e.status >= 500
            : e is http.ClientException || e is TimeoutException;
        if (!temporary || ++failures >= 5) rethrow;
        continue;
      }
      if (scope != owner || user == null) throw StateError('Session changed');
      onChange?.call(current);
    }
    if (current['status'] != 'COMPLETED') {
      throw StateError(current['error'] ?? 'Job ${current['status']}');
    }
    return current;
  }

  /// Finds the people in a photo, left to right, as fractions of its size.
  Future<List<Rect>> findPeople(Uint8List bytes, String filename) async {
    final job = await finishJob(
      object(
        await api.request(
          'imports/people/jobs',
          method: 'POST',
          file: bytes,
          fileName: filename,
        ),
      ),
    );
    return [
      for (final person in objects(job['result']['people']))
        Rect.fromLTRB(
          (person['left'] as num).toDouble(),
          (person['top'] as num).toDouble(),
          (person['right'] as num).toDouble(),
          (person['bottom'] as num).toDouble(),
        ),
    ];
  }

  /// Removes the background on the server without saving a sticker.
  Future<Uint8List> cutout(
    Uint8List bytes,
    String filename,
    Json options,
  ) async {
    final job = await finishJob(
      object(
        await api.request(
          'imports/cutout/jobs',
          method: 'POST',
          file: bytes,
          fileName: filename,
          fields: options,
        ),
      ),
    );
    return await api.request('imports/cutout/jobs/${job['id']}/file', raw: true)
        as Uint8List;
  }

  Future<void> upload(
    String packId,
    Uint8List bytes,
    String filename,
    Json options, {
    String? replace,
    bool tray = false,
  }) async {
    final detail = await pack(packId);
    final path = tray
        ? 'packs/$packId/tray-icon'
        : replace != null
        ? 'packs/$packId/stickers/$replace/file/jobs'
        : 'packs/$packId/stickers/jobs';
    final result = await api.request(
      path,
      method: replace == null ? 'POST' : 'PUT',
      file: bytes,
      fileName: filename,
      fields: options,
      version: '${detail['imageDataVersion']}',
    );
    if (!tray) {
      final job = await track({...object(result), 'label': filename}, packId);
      await afterPackMutation(packId);
      // Keep a warning from the refresh: it matters more than this message.
      notice ??= savedMessage(object(job['result']));
      return;
    }
    await afterPackMutation(packId);
  }

  Future<void> importSticker(
    String packId,
    Uint8List bytes,
    String filename,
  ) async {
    await api.request(
      'packs/$packId/stickers',
      method: 'POST',
      file: bytes,
      fileName: filename,
      fields: {'backgroundRemovalMode': 'none'},
    );
  }

  Future<Uint8List> export(String id) async {
    await track(
      object(
        await api.request('packs/$id/export/jobs', method: 'POST', data: {}),
      ),
      id,
    );
    return await api.request('packs/$id/export', raw: true) as Uint8List;
  }
}

/// What the server saved: it lowers the quality until the file fits.
String savedMessage(Json sticker) {
  final encoding = object(sticker['encoding']);
  final softened = encoding['softened'] == true ? ', softened to fit' : '';
  final size = ((sticker['sizeBytes'] as num) / 1024).ceil();
  return 'Sticker saved at quality ${encoding['quality']}$softened · $size KB';
}
