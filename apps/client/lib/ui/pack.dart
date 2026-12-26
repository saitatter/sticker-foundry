import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/store.dart';
import '../core/native_bridge.dart';
import '../editor/image_editor.dart';
import '../editor/editor_renderer.dart';
import 'common.dart';
import 'sticker_grid.dart';
import 'pack_settings.dart';
import 'activity_panel.dart';
import 'comment_panel.dart';
import 'sticker_source.dart';
import 'sticker_image.dart';

part 'pack_overview.dart';
part 'pack_actions.dart';

class PackScreen extends StatefulWidget {
  final FoundryStore store;
  final String id;
  final bool public;
  final String section;
  const PackScreen({
    super.key,
    required this.store,
    required this.id,
    this.public = false,
    this.section = 'stickers',
  });
  @override
  State<PackScreen> createState() => _PackScreenState();
}

class _PackScreenState extends State<PackScreen> {
  // Lets the sections in the part files update this state.
  void rebuild(VoidCallback change) => setState(change);

  FoundryStore get s => widget.store;
  String get base => 'packs/${widget.id}';
  Json? pack;
  Future<dynamic>? latestActivity;
  String? failure;
  int tab = 0;
  final selected = <String>{};
  String? selectionAnchor;
  final keyboardFocus = FocusNode(debugLabel: 'Pack shortcuts');
  @override
  void dispose() {
    s.removeListener(followConnection);
    keyboardFocus.dispose();
    super.dispose();
  }

  void readSection() {
    tab = switch (widget.section) {
      'collaboration' => 1,
      'activity' => 2,
      'settings' => 3,
      'overview' => 4,
      _ => 0,
    };
  }

  bool get edit => !widget.public && pack?['canEdit'] == true && !s.offline;
  bool get manage => !widget.public && pack?['canManage'] == true && !s.offline;
  // Visitors of a public pack have no comments or activity.
  bool get member => !widget.public && pack?['isMember'] != false;
  @override
  void initState() {
    super.initState();
    readSection();
    wasOffline = s.offline;
    s.addListener(followConnection);
    load();
  }

  late bool wasOffline;

  /// Replaces the downloaded copy once the server can be reached again.
  void followConnection() {
    final back = wasOffline && !s.offline;
    wasOffline = s.offline;
    if (back && !widget.public) load();
  }

  Future<void> load() async {
    try {
      final value = widget.public
          ? object(await s.api.request('public/$base', auth: false))
          : await s.pack(widget.id);
      if (mounted) {
        setState(() {
          pack = value;
          latestActivity = null;
          failure = null;
        });
        if (edit &&
            s.pendingSharePackId == widget.id &&
            s.pendingShared.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                s.pendingSharePackId == widget.id &&
                s.pendingShared.isNotEmpty) {
              upload(fromShare: true);
            }
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => failure = userMessage(e));
    }
  }

  @override
  void didUpdateWidget(covariant PackScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.public != widget.public ||
        oldWidget.section != widget.section) {
      pack = null;
      failure = null;
      selected.clear();
      readSection();
      load();
    }
  }

  Future<void> mutate(String path, {String method = 'POST', Json? data}) =>
      s.run(() async {
        await s.api.request(path, method: method, data: data);
        await load();
        await s.afterPackMutation(widget.id);
      });
  void settings() => context.go('/app/packs/${widget.id}/settings');
  void selectSticker(String id, bool range) {
    final ids = objects(pack!['stickers'])
        .map((s) => s['id'] as String)
        .toList();
    setState(() {
      if (range && selectionAnchor != null && ids.contains(selectionAnchor)) {
        final a = ids.indexOf(selectionAnchor!), b = ids.indexOf(id);
        selected.addAll(ids.sublist(a < b ? a : b, (a > b ? a : b) + 1));
      } else {
        if (!selected.add(id)) selected.remove(id);
        selectionAnchor = id;
      }
    });
  }

  Future<void> dropSticker(List<String> ids) async {
    if (!edit || s.busy) return;
    await mutate('$base/stickers', method: 'PATCH', data: {'stickerIds': ids});
  }

  KeyEventResult keyboard(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent ||
        !edit ||
        tab != 0 ||
        isTextEditingFocused()) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey,
        modifier =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed;
    if (key == LogicalKeyboardKey.escape) {
      setState(() {
        selected.clear();
        selectionAnchor = null;
      });
      return KeyEventResult.handled;
    }
    if (s.busy) return KeyEventResult.ignored;
    if (modifier && key == LogicalKeyboardKey.keyA) {
      bulkAction('select-all');
      return KeyEventResult.handled;
    }
    final ids = objects(pack!['stickers'])
        .map((s) => s['id'] as String)
        .toList();
    if (ids.isEmpty) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyJ || key == LogicalKeyboardKey.keyK) {
      final delta = key == LogicalKeyboardKey.keyJ ? 1 : -1;
      final start = selectionAnchor == null
          ? (delta > 0 ? -1 : ids.length)
          : ids.indexOf(selectionAnchor!);
      final index = (start + delta).clamp(0, ids.length - 1);
      setState(() {
        selected
          ..clear()
          ..add(ids[index]);
        selectionAnchor = ids[index];
      });
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
    if (selected.isEmpty) return KeyEventResult.ignored;
    final status = {
      LogicalKeyboardKey.keyA: 'APPROVED',
      LogicalKeyboardKey.keyP: 'PENDING',
      LogicalKeyboardKey.keyN: 'NEEDS_WORK',
    }[key];
    if (status != null && !modifier) {
      bulkAction(status);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete) {
      deleteSelected();
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isShiftPressed &&
        selected.length == 1 &&
        [
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
        ].contains(key)) {
      reorder(selected.single, key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void openSticker(Json sticker) {
    if (edit) {
      editImage(sticker);
      return;
    }
    if (member) {
      comments(sticker);
      return;
    }
    showDialog(
      context: context,
      builder: (c) => Dialog(
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(32),
              child: InteractiveViewer(
                child: StickerImage(
                  store: s,
                  pack: pack!,
                  sticker: sticker,
                  public: true,
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  action(
                    Icons.share_outlined,
                    'Share sticker',
                    () => shareSticker(sticker, share: true),
                  ),
                  action(
                    Icons.download_outlined,
                    'Save image',
                    () => shareSticker(sticker, share: false),
                  ),
                  action(Icons.close, 'Close preview', () => Navigator.pop(c)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> export({bool share = false, bool wastickers = false}) =>
      s.run(() async {
        final suffix = wastickers ? '?format=wastickers' : '';
        final bytes = widget.public
            ? await s.api.request(
                'public/$base/export$suffix',
                auth: false,
                raw: true,
              ) as Uint8List
            : wastickers
            ? await s.api.request('$base/export$suffix', raw: true) as Uint8List
            : await s.export(widget.id);
        final ext = wastickers ? 'wastickers' : 'zip';
        await download(
          bytes,
          '${pack!['name']}.$ext',
          share: share,
          mimeType: wastickers ? 'application/octet-stream' : 'application/zip',
        );
      });
  void comments(Json sticker) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .8,
        child: CommentPanel(
          manage: manage,
          store: s,
          path: '$base/stickers/${sticker['id']}/comments',
        ),
      ),
    );
  }

  Future<void> reorder(String id, int delta) async {
    final ids = objects(pack!['stickers'])
        .map((e) => e['id'] as String)
        .toList();
    final index = ids.indexOf(id), target = index + delta;
    if (target < 0 || target >= ids.length) return;
    ids.removeAt(index);
    ids.insert(target, id);
    await mutate('$base/stickers', method: 'PATCH', data: {'stickerIds': ids});
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.public,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && widget.public) context.go('/discover');
    },
    child: Focus(
      focusNode: keyboardFocus,
      autofocus: true,
      onKeyEvent: keyboard,
      child: ListenableBuilder(
        listenable: s,
        builder: (_, _) => content(context),
      ),
    ),
  );
  Widget content(BuildContext context) {
    if (pack == null) {
      return Scaffold(
        appBar: AppBar(
          leading: widget.public
              ? BackButton(onPressed: () => context.go('/discover'))
              : null,
          title: const Text('Pack'),
        ),
        body: Center(
          child: failure == null
              ? const CircularProgressIndicator()
              : requestFailure(failure, load),
        ),
      );
    }
    final stickers = objects(pack!['stickers'])
        .where(
          (sticker) =>
              !widget.public ||
              pack!['requiresApproval'] != true ||
              sticker['reviewStatus'] == 'APPROVED',
        )
        .toList();
    final visibleJobs = s.jobs
        .where(
          (job) => job['packId'] == widget.id && job['status'] != 'COMPLETED',
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        leading: widget.public
            ? BackButton(onPressed: () => context.go('/discover'))
            : null,
        title: Text('${pack!['name']}'),
        actions: [
          if (edit)
            action(
              Icons.add_photo_alternate_outlined,
              'Add stickers',
              s.busy ? null : upload,
            ),
          PopupMenuButton<String>(
            enabled: !s.busy,
            tooltip: 'Pack actions',
            onSelected: (v) async {
              switch (v) {
                case 'settings':
                  settings();
                case 'tray':
                  await upload(tray: true);
                case 'manifest':
                  await s.run(() async {
                    final value = await s.api.request('$base/contents');
                    if (context.mounted) {
                      await showDialog(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Text('Export manifest'),
                          content: SingleChildScrollView(
                            child: SelectionArea(
                              child: Text(
                                const JsonEncoder.withIndent('  ')
                                    .convert(value),
                              ),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                    }
                  });
                case 'export':
                  await export();
                case 'share':
                  await export(share: true);
                case 'export-wastickers':
                  await export(wastickers: true);
                case 'share-wastickers':
                  await export(share: true, wastickers: true);
                case 'link':
                  await SharePlus.instance.share(
                    ShareParams(
                      text:
                          '${Uri.parse(s.api.baseUrl).resolve('/').toString()}share/${widget.id}',
                    ),
                  );
                case 'sync':
                  await s.run(() => s.sync(id: widget.id));
                case 'whatsapp':
                case 'business':
                  await s.run(() async {
                    if (!s.offline) await s.sync(id: widget.id);
                    s.notice = await NativeBridge.importPack(
                      widget.id,
                      business: v == 'business',
                    );
                  });
                case 'clone':
                  await s.run(() async {
                    final p = object(
                      await s.api.request(
                        '$base/clone',
                        method: 'POST',
                        data: {},
                      ),
                    );
                    await s.refresh();
                    if (context.mounted) {
                      context.go('/app/packs/${p['id']}/stickers');
                    }
                  });
                case 'delete':
                  if (await confirm(
                    context,
                    'Delete this pack and all its stickers?',
                  )) {
                    await s.run(() async {
                      await s.api.request(base, method: 'DELETE');
                      await s.removeCachedPack(widget.id);
                      await s.refresh();
                      if (context.mounted) context.go('/');
                    });
                  }
              }
            },
            itemBuilder: (_) => [
              if (!widget.public && pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'manifest',
                  child: Text('Preview export manifest'),
                ),
              if (manage)
                const PopupMenuItem(
                  value: 'settings',
                  child: Text('Pack settings'),
                ),
              if (edit)
                const PopupMenuItem(
                  value: 'tray',
                  child: Text('Change tray icon'),
                ),
              if (pack!['canExport'] == true)
                const PopupMenuItem(value: 'export', child: Text('Export ZIP')),
              if (pack!['canExport'] == true)
                const PopupMenuItem(value: 'share', child: Text('Share ZIP')),
              if (pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'export-wastickers',
                  child: Text('Export .wastickers'),
                ),
              if (pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'share-wastickers',
                  child: Text('Share .wastickers'),
                ),
              if (pack!['isPublic'] == true)
                const PopupMenuItem(
                  value: 'link',
                  child: Text('Share public link'),
                ),
              if (!widget.public && pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'sync',
                  child: Text('Download for offline use'),
                ),
              if (!widget.public &&
                  NativeBridge.android &&
                  pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'whatsapp',
                  child: Text('Add to WhatsApp'),
                ),
              if (!widget.public &&
                  NativeBridge.android &&
                  pack!['canExport'] == true)
                const PopupMenuItem(
                  value: 'business',
                  child: Text('Add to WhatsApp Business'),
                ),
              if (s.user != null && !s.offline)
                const PopupMenuItem(value: 'clone', child: Text('Clone pack')),
              if (manage)
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete pack'),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          messages(s),
          if (edit && s.recoveredPhoto?.packId == widget.id)
            MaterialBanner(
              content: const Text('Your selected image is ready to edit.'),
              actions: [
                TextButton(
                  onPressed: () => s.clearPhotoRecovery(),
                  child: const Text('Discard'),
                ),
                TextButton(
                  onPressed: () => upload(resumePhoto: true),
                  child: const Text('Resume editing'),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${pack!['publisher']} · ${stickers.length}/30 stickers${pack!['isAnimated'] == true ? ' · Animated' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (pack!['description'] != null)
                  Tooltip(
                    message: pack!['description'],
                    child: const Icon(Icons.info_outline, size: 20),
                  ),
              ],
            ),
          ),
          if (!widget.public)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.grid_view),
                    label: MediaQuery.sizeOf(context).width >= 600
                        ? const Text('Stickers')
                        : null,
                    tooltip: MediaQuery.sizeOf(context).width < 600
                        ? 'Stickers'
                        : null,
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.group_outlined),
                    label: MediaQuery.sizeOf(context).width >= 600
                        ? const Text('People')
                        : null,
                    tooltip: MediaQuery.sizeOf(context).width < 600
                        ? 'People'
                        : null,
                  ),
                  if (member || tab == 2)
                    ButtonSegment(
                      value: 2,
                      icon: Icon(Icons.history),
                      label: MediaQuery.sizeOf(context).width >= 600
                          ? const Text('Activity')
                          : null,
                      tooltip: MediaQuery.sizeOf(context).width < 600
                          ? 'Activity'
                          : null,
                    ),
                  ButtonSegment(
                    value: 4,
                    icon: const Icon(Icons.dashboard_outlined),
                    label: MediaQuery.sizeOf(context).width >= 600
                        ? const Text('Overview')
                        : null,
                    tooltip: MediaQuery.sizeOf(context).width < 600
                        ? 'Overview'
                        : null,
                  ),
                  if (manage || tab == 3)
                    ButtonSegment(
                      value: 3,
                      icon: Icon(Icons.settings_outlined),
                      label: MediaQuery.sizeOf(context).width >= 600
                          ? const Text('Settings')
                          : null,
                      tooltip: MediaQuery.sizeOf(context).width < 600
                          ? 'Settings'
                          : null,
                    ),
                ],
                selected: {tab},
                onSelectionChanged: (v) => context.go(
                  '/app/packs/${widget.id}/${['stickers', 'collaboration', 'activity', 'settings', 'overview'][v.first]}',
                ),
              ),
            ),
          if (selected.isNotEmpty)
            Row(
              children: [
                action(
                  Icons.close,
                  'Clear selection',
                  () => setState(selected.clear),
                ),
                Text('${selected.length} selected'),
                const Spacer(),
                action(Icons.copy, 'Copy', () => moveOrCopy(false)),
                action(
                  Icons.drive_file_move_outline,
                  'Move',
                  () => moveOrCopy(true),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Bulk actions',
                  onSelected: bulkAction,
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'APPROVED',
                      child: Text('Approve selected'),
                    ),
                    const PopupMenuItem(
                      value: 'PENDING',
                      child: Text('Mark pending'),
                    ),
                    const PopupMenuItem(
                      value: 'NEEDS_WORK',
                      child: Text('Mark needs work'),
                    ),
                    const PopupMenuItem(
                      value: 'emoji',
                      child: Text('Apply emoji'),
                    ),
                    const PopupMenuItem(
                      value: 'alt',
                      child: Text('Generate descriptions'),
                    ),
                    const PopupMenuItem(
                      value: 'select-all',
                      child: Text('Select all'),
                    ),
                  ],
                ),
                action(Icons.delete_outline, 'Delete selected', deleteSelected),
              ],
            ),
          Expanded(
            child: tab == 4
                ? overview()
                : tab == 3
                ? (manage
                      ? PackSettingsPanel(store: s, pack: pack!, reload: load)
                      : const Center(
                          child: Text('Pack owner permission required'),
                        ))
                : tab == 1
                ? people()
                : tab == 2
                ? activity()
                : StickerGrid(
                    stickers: stickers,
                    selected: Set.unmodifiable(selected),
                    editable: edit && !s.busy,
                    public: !member,
                    showSlots: edit,
                    add: edit && !s.busy ? upload : null,
                    changeTray: edit && !s.busy
                        ? () => upload(tray: true)
                        : null,
                    tray: FutureBuilder<Uint8List?>(
                      future: s.cover(pack!, public: widget.public),
                      builder: (_, snap) => snap.hasData
                          ? Image.memory(
                              snap.data!,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.broken_image_outlined,
                                size: 32,
                              ),
                            )
                          : const Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 32,
                            ),
                    ),
                    focusId: selectionAnchor,
                    image: (sticker) => StickerImage(
                      store: s,
                      pack: pack!,
                      sticker: sticker,
                      public: widget.public,
                    ),
                    open: openSticker,
                    select: selectSticker,
                    drop: dropSticker,
                    action: stickerAction,
                  ),
          ),
          if (!widget.public && visibleJobs.isNotEmpty)
            SizedBox(
              height: 64,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: visibleJobs
                    .map(
                      (j) => Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Text(
                              '${fieldLabel('${j['label'] ?? j['type'] ?? 'Processing'}')}: ${fieldLabel('${j['status']}')} ${j['progress'] ?? 0}%',
                            ),
                            if (['QUEUED', 'PROCESSING'].contains(j['status']))
                              action(
                                Icons.cancel_outlined,
                                'Cancel job',
                                () => s.run(() async {
                                  await s.api.request(
                                    'jobs/${j['id']}/cancel',
                                    method: 'POST',
                                  );
                                }),
                              ),
                            if (['FAILED', 'CANCELLED'].contains(j['status']))
                              action(
                                Icons.refresh,
                                'Retry job',
                                () => s.run(() async {
                                  await s.track(
                                    object(
                                      await s.api.request(
                                        'jobs/${j['id']}/retry',
                                        method: 'POST',
                                      ),
                                    ),
                                    widget.id,
                                  );
                                  await load();
                                }),
                              ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
        ],
      ),
    );
  }
}
