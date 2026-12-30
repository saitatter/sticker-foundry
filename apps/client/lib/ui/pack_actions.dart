part of 'pack.dart';

extension _PackActions on _PackScreenState {
  CutoutPreviewer? get cutoutPreviewer => s.offline ? null : s.cutout;
  PeopleFinder? get peopleFinder => s.offline ? null : s.findPeople;

  Future<void> upload({
    String? replace,
    bool tray = false,
    bool resumePhoto = false,
    bool fromShare = false,
  }) async {
    if (replace == null && !tray && objects(pack!['stickers']).length >= 30) {
      s.error = 'A pack can contain at most 30 stickers.';
      s.changed();
      return;
    }
    final scope = s.scope;
    List<StickerInput> files;
    try {
      if (fromShare) {
        final shared = List<SharedMediaItem>.of(
          s.pendingShared.where((item) => !item.isWastickers),
        );
        s.pendingSharePackId = null;
        s.changed();
        if (shared.isEmpty) return;
        files = [
          for (final item in shared)
            StickerInput(
              item.name,
              () => NativeBridge.readSharedItem(item.id),
              () async => item.size,
              isVideo: item.isVideo,
              onHandled: () => s.releaseSharedItem(item.id),
            ),
        ];
      } else if (resumePhoto) {
        final recovered = s.recoveredPhoto;
        if (recovered == null || recovered.packId != widget.id) return;
        files = recovered.files.map(StickerInput.photo).toList();
        await s.clearPhotoRecovery();
      } else if (replace != null || tray) {
        final picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'avif'],
        );
        files = [
          for (final file in picked)
            StickerInput(file.name, file.readAsBytes, file.length),
        ];
      } else {
        files = await pickStickerInputs(context, s, pack!);
      }
    } catch (e) {
      s.error = userMessage(e);
      s.changed();
      return;
    }
    if (!mounted || s.scope != scope) return;
    EditorRecipe? sharedRecipe;
    for (final file in (replace != null || tray ? files.take(1) : files)) {
      if (!mounted || s.scope != scope) return;
      if (!tray && replace == null && objects(pack!['stickers']).length >= 30) {
        s.error = 'A pack can contain at most 30 stickers.';
        s.changed();
        return;
      }
      Uint8List bytes;
      try {
        bytes = await file.bytes();
      } catch (e) {
        s.error = userMessage(e);
        s.changed();
        return;
      }
      if (!mounted || s.scope != scope) return;
      final isAnimated = pack?['isAnimated'] == true && !tray;
      var inputName = file.name;
      if (file.isVideo) {
        if (!isAnimated) {
          s.error = 'Use an animated pack for video clips.';
          s.changed();
          return;
        }
        Uint8List? converted;
        await s.run(() async {
          converted = await s.api.request(
            'imports/video',
            method: 'POST',
            raw: true,
            file: bytes,
            fileName: file.name,
          ) as Uint8List;
        });
        if (s.error != null ||
            converted == null ||
            !mounted ||
            s.scope != scope) {
          return;
        }
        bytes = converted!;
        inputName = 'video-sticker.webp';
      }
      EditedMedia? media;
      if (sharedRecipe != null) {
        await s.run(() async {
          media = await renderEditedMedia(
            bytes,
            inputName,
            sharedRecipe!,
            animated: isAnimated,
          );
        });
        if (s.error != null) break;
      } else {
        media = await editMedia(
          context,
          bytes,
          inputName,
          animated: isAnimated,
          tray: tray,
          allowBatch: files.length > 1 && replace == null && !tray,
          initial: file.recipe,
          textOnly: file.textOnly,
          previewCutout: !isAnimated && !tray ? cutoutPreviewer : null,
          findPeople: !isAnimated && !tray ? peopleFinder : null,
        );
        if (media?.applyToAll == true) {
          sharedRecipe = media!.recipe?.forOtherPhotos();
        }
      }
      if (media == null) {
        await file.onHandled?.call();
        continue;
      }
      if (s.scope != scope) return;
      await s.run(() async {
        await s.upload(
          widget.id,
          media!.bytes,
          media!.name,
          media!.options,
          replace: replace,
          tray: tray,
        );
        await load();
      });
      if (s.error != null) break;
      await file.onHandled?.call();
    }
  }

  Future<void> editImage(Json sticker) async {
    await s.run(() async {
      final bytes = await s.sticker(pack!, sticker);
      if (bytes == null || !mounted) return;
      final media = await editMedia(
        context,
        bytes,
        sticker['fileName'],
        animated: pack?['isAnimated'] == true,
        previewCutout: pack?['isAnimated'] != true ? cutoutPreviewer : null,
        findPeople: pack?['isAnimated'] != true ? peopleFinder : null,
        initial: EditorRecipe(
          document: EditDocument(),
          emojis: (sticker['emojis'] as List? ?? []).join(', '),
          accessibilityText: '${sticker['accessibilityText'] ?? ''}',
          includeEmptyMetadata: true,
        ),
      );
      if (media != null) {
        await s.upload(
          widget.id,
          media.bytes,
          media.name,
          media.options,
          replace: sticker['id'],
        );
        await load();
      }
    });
  }

  Future<void> bulkUpdate(
    Json Function(Json) data, {
    String success = 'Selected stickers updated',
  }) async {
    final ids = Set<String>.from(selected);
    await s.run(() async {
      for (final sticker in objects(
        pack!['stickers'],
      ).where((sticker) => ids.contains(sticker['id']))) {
        await s.api.request(
          '$base/stickers/${sticker['id']}',
          method: 'PATCH',
          data: data(sticker),
        );
      }
      await load();
      await s.afterPackMutation(widget.id);
    }, success: success);
    if (mounted && !isTextEditingFocused()) keyboardFocus.requestFocus();
  }

  Future<void> bulkAction(String value) async {
    if (value == 'select-all') {
      rebuild(
        () => selected.addAll(
          objects(pack!['stickers']).map((v) => v['id'] as String),
        ),
      );
      return;
    }
    if (value == 'emoji') {
      final data = await formDialog(
        context,
        'Apply emoji to selected stickers',
        {'emojis': 'Emoji (comma separated)'},
      );
      if (data != null) {
        final emojis = (data['emojis'] as String)
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .take(3)
            .toList();
        await bulkUpdate((_) => {'emojis': emojis});
      }
    } else if (value == 'alt') {
      final stickers = objects(pack!['stickers']);
      await bulkUpdate(
        (sticker) => {
          'accessibilityText': String.fromCharCodes(
            '${pack!['name']} sticker ${stickers.indexWhere((s) => s['id'] == sticker['id']) + 1} ${(sticker['emojis'] as List? ?? []).join(' ')}'
                .runes
                .take(125),
          ),
        },
      );
    } else {
      await bulkUpdate((_) => {'reviewStatus': value});
    }
  }

  Future<void> deleteSelected() async {
    final ids = selected.toList();
    if (ids.isEmpty ||
        !await confirm(context, 'Delete ${ids.length} stickers?')) {
      return;
    }
    await s.run(() async {
      for (final id in ids) {
        await s.api.request('$base/stickers/$id', method: 'DELETE');
      }
      selected.clear();
      await load();
      await s.afterPackMutation(widget.id);
    });
  }

  Future<void> shareSticker(Json sticker, {bool share = true}) async {
    await s.run(() async {
      final bytes = widget.public
          ? await s.api.request(
              stickerPath(pack!, sticker, public: true),
              auth: false,
              raw: true,
            ) as Uint8List
          : await s.sticker(pack!, sticker);
      if (bytes == null) {
        throw StateError('This sticker is not available right now.');
      }
      final list = objects(pack!['stickers']);
      final index = list.indexWhere((item) => item['id'] == sticker['id']);
      final safePack = '${pack!['name'] ?? 'sticker'}'
          .replaceAll(RegExp(r'[^\w\- ]+'), '')
          .trim()
          .replaceAll(RegExp(r'\s+'), '-');
      final name = index >= 0 && safePack.isNotEmpty
          ? '$safePack-${index + 1}.webp'
          : '${sticker['fileName'] ?? 'sticker.webp'}';
      await download(bytes, name, share: share, mimeType: 'image/webp');
    });
  }

  Future<void> stickerAction(String value, Json sticker) async {
    final id = sticker['id'] as String;
    switch (value) {
      case 'select':
        selectSticker(id, false);
      case 'edit':
        await editImage(sticker);
      case 'replace':
        await upload(replace: id);
      case 'details':
        await metadata(sticker);
      case 'share':
        await shareSticker(sticker, share: true);
      case 'save':
        await shareSticker(sticker, share: false);
      case 'comments':
        comments(sticker);
      case 'up':
        await reorder(id, -1);
      case 'down':
        await reorder(id, 1);
      case 'delete':
        if (await confirm(context, 'Delete this sticker?')) {
          await mutate('$base/stickers/$id', method: 'DELETE');
        }
    }
  }

  Future<void> moveOrCopy(bool move) async {
    final targets = s.packs
        .where(
          (p) =>
              p['id'] != widget.id &&
              p['canEdit'] == true &&
              p['isAnimated'] == pack!['isAnimated'],
        )
        .toList();
    if (targets.isEmpty) {
      s.error = 'Create another compatible pack first.';
      s.changed();
      return;
    }
    final target = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(move ? 'Move stickers to' : 'Copy stickers to'),
        children: targets
            .map(
              (p) => SimpleDialogOption(
                onPressed: () => Navigator.pop(c, p['id']),
                child: Text(p['name']),
              ),
            )
            .toList(),
      ),
    );
    if (target != null) {
      await mutate(
        '$base/stickers/${move ? 'move' : 'copy'}',
        data: {'targetPackId': target, 'stickerIds': selected.toList()},
      );
      if (s.error == null) {
        await s.afterPackMutation(target);
      }
      if (mounted) rebuild(selected.clear);
    }
  }

  Future<void> metadata(Json sticker) async {
    final d = await formDialog(
      context,
      'Sticker details',
      {
        'emojis': 'Emoji (separate with commas)',
        'accessibilityText': 'Accessibility description',
      },
      values: {
        ...sticker,
        'emojis': (sticker['emojis'] as List? ?? []).join(','),
      },
      choices: {
        'reviewStatus': ['PENDING', 'APPROVED', 'NEEDS_WORK'],
      },
      optional: {'emojis', 'accessibilityText'},
    );
    if (d != null) {
      d['emojis'] = (d['emojis'] as String)
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      await mutate('$base/stickers/${sticker['id']}', method: 'PATCH', data: d);
    }
  }
}
