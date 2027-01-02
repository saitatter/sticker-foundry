import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'editor_document.dart';
import 'editor_painter.dart';
import 'editor_renderer.dart';
import 'people_picker.dart';
import '../core/api.dart' show Json, userMessage;
import '../ui/common.dart' show isTextEditingFocused;
export 'editor_document.dart';

part 'image_editor_panel.dart';

typedef CutoutPreviewer = Future<Uint8List> Function(
  Uint8List bytes,
  String name,
  Json options,
);

typedef PeopleFinder = Future<List<Rect>> Function(
  Uint8List bytes,
  String name,
);

enum EditorTool {
  move,
  crop,
  freehand,
  text,
  draw,
  decorate,
  erase,
  restore,
  adjust,
  effects,
  background,
  animation,
  details,
}

Future<EditedMedia?> editMedia(
  BuildContext context,
  Uint8List bytes,
  String name, {
  bool animated = false,
  bool tray = false,
  bool allowBatch = false,
  bool textOnly = false,
  EditorRecipe? initial,
  CutoutPreviewer? previewCutout,
  PeopleFinder? findPeople,
}) => Navigator.of(context).push<EditedMedia>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => ImageEditor(
      bytes: bytes,
      name: name,
      animated: animated,
      tray: tray,
      allowBatch: allowBatch,
      textOnly: textOnly,
      initial: initial,
      previewCutout: previewCutout,
      findPeople: findPeople,
    ),
  ),
);

class ImageEditor extends StatefulWidget {
  final Uint8List bytes;
  final String name;
  final bool animated, tray, allowBatch, textOnly;
  final EditorRecipe? initial;
  final CutoutPreviewer? previewCutout;
  final PeopleFinder? findPeople;
  const ImageEditor({
    super.key,
    required this.bytes,
    required this.name,
    this.animated = false,
    this.tray = false,
    this.allowBatch = false,
    this.textOnly = false,
    this.initial,
    this.previewCutout,
    this.findPeople,
  });
  @override
  State<ImageEditor> createState() => _ImageEditorState();
}

class _ImageEditorState extends State<ImageEditor>
    with SingleTickerProviderStateMixin {
  // Lets the sections in the part files update this state.
  void rebuild(VoidCallback change) => setState(change);

  ui.Image? preview;
  EditDocument doc = EditDocument();
  final List<EditDocument> undo = [], redo = [];
  EditorTool tool = EditorTool.move;
  final emoji = TextEditingController(), alt = TextEditingController();
  double brush = .05, drawWidth = .025, zoom = 1, baseZoom = 1;
  Color drawColor = Colors.red;
  double baseLayerSize = .09, baseLayerRotation = 0;
  Offset baseLayerPosition = const Offset(.5, .5);
  Offset pan = Offset.zero,
      basePan = Offset.zero,
      startFocal = Offset.zero,
      startPoint = Offset.zero;
  Rect startCrop = const Rect.fromLTWH(0, 0, 1, 1);
  // A pinch resizes the image itself, except where fingers paint or hold a layer.
  int pointers = 0;
  bool pinched = false, gestureSaved = false;
  Rect pinchCrop = const Rect.fromLTWH(0, 0, 1, 1);
  double pinchScale = 1, baseImageScale = 1;
  Offset pinchOffset = Offset.zero, baseImageOffset = Offset.zero;
  int selectedText = -1, selectedDecoration = -1, cropCorner = -1;
  List<Offset> lassoDraft = [];
  Offset? loupeCanvasPoint, loupeLocalPoint;
  bool get usesLoupe => [
    EditorTool.freehand,
    EditorTool.draw,
    EditorTool.erase,
    EditorTool.restore,
  ].contains(tool);
  String background = 'none';
  int personBorderWidth = 0;
  List<int> people = [];
  int peopleFound = 0;
  // The framing of the photo the people were chosen on.
  Object? peopleFraming;
  List<int> get chosenPeople =>
      peopleFraming == doc.framing ? people : const [];
  bool findingPeople = false;
  // Short clips fit WhatsApp's size limit at 30 frames a second.
  double? chosenFps, savedFps;
  double get fps =>
      chosenFps ?? savedFps ?? (trim.end - trim.start < 2.6 ? 30 : 15);
  double quality = 82;
  double get threshold => doc.threshold;
  set threshold(double v) => doc.threshold = v;
  double get feather => doc.feather;
  set feather(double v) => doc.feather = v;
  double get speckle => doc.speckle;
  set speckle(double v) => doc.speckle = v;
  bool get cleanup => doc.cleanup;
  set cleanup(bool v) => doc.cleanup = v;
  bool exporting = false,
      cutoutRunning = false,
      cutoutApplied = false,
      compare = false,
      optimize = false,
      compressAnimation = true,
      applyAll = false,
      playing = false;
  late Uint8List activeBytes = widget.bytes;
  ui.Image? originalFrame;
  final frames = <ui.Image>[];
  AnimationTiming timing = AnimationTiming([]);
  late final timeline = AnimationController(vsync: this)..addListener(tick);
  int frameIndex = 0, previewEpoch = 0;
  String? preparedKey;
  RangeValues trim = const RangeValues(0, 1);
  double duration = 1;
  String? failure;
  double exportProgress = 0;
  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      doc = initial.document.copy();
      background = initial.background;
      personBorderWidth = initial.personBorderWidth;
      people = List.of(initial.people);
      peopleFraming = doc.framing;
      chosenFps = initial.fps;
      quality = initial.quality;
      optimize = initial.optimize;
      compressAnimation = initial.animatedCompress;
      emoji.text = initial.emojis;
      alt.text = initial.accessibilityText;
    }
    _load().then((_) async {
      if (widget.textOnly && mounted && failure == null) {
        await text();
        if (mounted && doc.texts.isEmpty) Navigator.pop(context);
      }
    });
  }

  Future<void> _load() async {
    final loaded = <ui.Image>[];
    ui.Codec? codec;
    try {
      codec = await editorCodec(
        widget.bytes,
        maxSide: widget.animated ? 256 : 1024,
      );
      if (codec.frameCount > 1000) {
        throw const FormatException(
          'This animation has too many frames to edit on this device.',
        );
      }
      if (widget.animated && codec.frameCount < 2) {
        throw const FormatException(
          'Choose an animated GIF or WebP for this pack.',
        );
      }
      final count = widget.animated && !widget.tray ? codec.frameCount : 1;
      final delays = <int>[];
      for (var i = 0; i < count; i++) {
        final frame = await codec.getNextFrame();
        loaded.add(frame.image);
        delays.add(frame.duration.inMilliseconds);
        if (!mounted) throw StateError('Editor closed');
      }
      timing = AnimationTiming(delays);
      duration = widget.animated ? timing.seconds : 1;
      frames.addAll(loaded);
      loaded.clear();
      if (widget.animated && widget.initial != null && chosenFps == null) {
        savedFps = (frames.length / duration).clamp(1, 30).roundToDouble();
      }
      if (!widget.animated && frames.isNotEmpty) {
        originalFrame = frames.first.clone();
      }
      final start = (widget.initial?.trimStart ?? 0.0)
          .clamp(0.0, math.max(0.0, duration - .1))
          .toDouble();
      trim = RangeValues(
        start,
        (widget.initial?.trimEnd ?? 10).clamp(start + .01, duration),
      );
      timeline.duration = Duration(
        milliseconds: math.max(1, (duration * 1000).round()),
      );
      timeline.value = trim.start / duration;
      frameIndex = widget.animated ? timing.frameAt(trim.start) : 0;
      await updatePreview();
    } catch (e) {
      if (mounted) setState(() => failure = 'Could not open image: $e');
    } finally {
      codec?.dispose();
      for (final frame in loaded) {
        frame.dispose();
      }
    }
  }

  Future<void> updatePreview() async {
    if (frames.isEmpty || !mounted) return;
    final key = '$frameIndex/${doc.pixelSignature}';
    if (key == preparedKey) return;
    preparedKey = key;
    final epoch = ++previewEpoch;
    try {
      final value = await prepareEditorFrame(frames[frameIndex], doc.copy());
      if (!mounted || epoch != previewEpoch) {
        value.dispose();
        return;
      }
      final old = preview;
      setState(() => preview = value);
      old?.dispose();
    } catch (e) {
      if (mounted && epoch == previewEpoch) {
        preparedKey = null;
        setState(() => failure = 'Preview failed: $e');
      }
    }
  }

  void tick() {
    if (!mounted || frames.isEmpty || !widget.animated) return;
    final next = timing.frameAt(timeline.value * duration);
    if (next != frameIndex) {
      frameIndex = next;
      updatePreview();
    }
    setState(() {});
  }

  void play() {
    setState(() => playing = !playing);
    if (playing) {
      timeline.repeat(
        min: trim.start / duration,
        max: trim.end / duration,
        period: Duration(
          milliseconds: ((trim.end - trim.start) * 1000).round(),
        ),
      );
    } else {
      timeline.stop();
    }
  }

  void seek(double seconds) {
    timeline.stop();
    playing = false;
    timeline.value = (seconds / duration).clamp(0, 1);
    tick();
  }

  EditorRecipe get recipe => EditorRecipe(
    document: doc.copy(),
    background: background,
    personBorderWidth: personBorderWidth,
    people: List.of(chosenPeople),
    emojis: emoji.text,
    accessibilityText: alt.text,
    trimStart: trim.start,
    trimEnd: trim.end,
    fps: fps,
    quality: quality,
    optimize: optimize,
    animatedCompress: compressAnimation,
    includeEmptyMetadata: widget.initial?.includeEmptyMetadata ?? false,
  );

  @override
  void dispose() {
    previewEpoch++;
    timeline.dispose();
    preview?.dispose();
    originalFrame?.dispose();
    for (final frame in frames) {
      frame.dispose();
    }
    emoji.dispose();
    alt.dispose();
    super.dispose();
  }

  void checkpoint() {
    undo.add(doc.copy());
    if (undo.length > 40) undo.removeAt(0);
    redo.clear();
  }

  void change(VoidCallback action) {
    checkpoint();
    setState(action);
    updatePreview();
  }

  void history(bool back) {
    final from = back ? undo : redo, to = back ? redo : undo;
    if (from.isEmpty) return;
    setState(() {
      to.add(doc.copy());
      doc = from.removeLast();
    });
    updatePreview();
  }

  // Layers move with the finger instead of jumping under it.
  Offset dragged(Offset delta) => Offset(
    (baseLayerPosition.dx + delta.dx).clamp(0.0, 1.0),
    (baseLayerPosition.dy + delta.dy).clamp(0.0, 1.0),
  );

  // Layers follow the fingers at once, also when they only rotate.
  Widget quickLayerGestures(Widget child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      gestureSettings: [EditorTool.text, EditorTool.decorate].contains(tool)
          ? const DeviceGestureSettings(touchSlop: 1)
          : null,
    ),
    child: child,
  );

  bool get resizesImage => !const [
    EditorTool.freehand,
    EditorTool.text,
    EditorTool.draw,
    EditorTool.decorate,
    EditorTool.erase,
    EditorTool.restore,
  ].contains(tool);

  void pointerDown() {
    if (++pointers == 1) {
      pinched = gestureSaved = false;
      pinchCrop = doc.crop;
      pinchScale = doc.imageScale;
      pinchOffset = doc.imageOffset;
    } else if (resizesImage && pointers == 2 && !pinched) {
      // The first finger may have nudged things before the second landed.
      setState(() {
        pinched = true;
        doc.crop = pinchCrop;
        doc.imageScale = pinchScale;
        doc.imageOffset = pinchOffset;
      });
    }
  }

  // Keeps the part of the image under the fingers under them while it grows.
  void pinchImage(Offset from, Offset to, double factor) {
    final scale = (baseImageScale * factor).clamp(.25, 3.0);
    final grown = scale / baseImageScale;
    const middle = Offset(.5, .5);
    var shift = (to - middle) - (from - middle) * grown;
    // The image is flipped after it is rotated, so undo them in that order.
    shift = Offset(
      doc.flipX ? -shift.dx : shift.dx,
      doc.flipY ? -shift.dy : shift.dy,
    );
    for (var i = 0; i < (4 - doc.rotation % 4) % 4; i++) {
      shift = Offset(-shift.dy, shift.dx);
    }
    final moved = baseImageOffset * grown + shift;
    doc.imageScale = scale;
    doc.imageOffset = Offset(
      moved.dx.clamp(-1.0, 1.0),
      moved.dy.clamp(-1.0, 1.0),
    );
  }

  Offset point(Offset local, Size size) {
    final side = math.min(size.width, size.height) * .90;
    final origin =
        Offset((size.width - side) / 2, (size.height - side) / 2) + pan;
    return Offset(
      ((local.dx - origin.dx - side / 2) / zoom + side / 2) / side,
      ((local.dy - origin.dy - side / 2) / zoom + side / 2) / side,
    );
  }

  Future<void> text({int? index}) async {
    var draft = index == null ? '' : doc.texts[index].text;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Sticker text'),
          content: TextFormField(
            initialValue: draft,
            onChanged: (value) => setDialogState(() => draft = value),
            autofocus: true,
            maxLength: 80,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Text'),
            onFieldSubmitted: (s) {
              if (s.trim().isNotEmpty) Navigator.pop(context, s);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: draft.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, draft),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (value == null || !mounted) return;
    change(() {
      if (index == null) {
        final centered = widget.textOnly && doc.texts.isEmpty;
        doc.texts.add(
          TextLayer(
            value,
            Offset(.5, centered ? .5 : .8),
            centered ? .18 : .09,
          ),
        );
        selectedText = doc.texts.length - 1;
      } else {
        doc.texts[index].text = value;
      }
      tool = EditorTool.text;
    });
  }

  Future<void> choosePeople() async {
    final finder = widget.findPeople;
    if (finder == null || findingPeople || cutoutRunning || exporting) return;
    setState(() {
      findingPeople = true;
      failure = null;
    });
    try {
      // Look at the same picture the server will cut out, edits included.
      final framing = doc.framing;
      final photo = await renderEditedMedia(activeBytes, widget.name, recipe);
      final found = await finder(photo.bytes, photo.name);
      final codec = await editorCodec(photo.bytes, maxSide: 1024);
      final shown = (await codec.getNextFrame()).image;
      final aspectRatio = shown.width / shown.height;
      shown.dispose();
      codec.dispose();
      if (!mounted) return;
      if (found.length < 2) {
        setState(() => people = []);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              found.isEmpty
                  ? 'No people were found in this photo.'
                  : 'Only one person was found in this photo.',
            ),
          ),
        );
        return;
      }
      setState(() => findingPeople = false);
      final chosen = await showDialog<List<int>>(
        context: context,
        builder: (_) => PeoplePicker(
          photo: photo.bytes,
          aspectRatio: aspectRatio,
          people: found,
          chosen: chosenPeople.where((i) => i < found.length).toList(),
        ),
      );
      if (mounted && chosen != null) {
        setState(() {
          people = chosen;
          peopleFound = found.length;
          peopleFraming = framing;
        });
      }
    } catch (e) {
      if (mounted) setState(() => failure = userMessage(e));
    } finally {
      if (mounted) setState(() => findingPeople = false);
    }
  }

  Future<void> runCutoutPreview() async {
    final previewer = widget.previewCutout;
    if (previewer == null ||
        background == 'none' ||
        cutoutRunning ||
        exporting ||
        widget.animated ||
        widget.tray) {
      return;
    }
    setState(() {
      cutoutRunning = true;
      failure = null;
    });
    ui.Codec? codec;
    ui.Image? nextFrame;
    try {
      final result = await previewer(
        activeBytes,
        widget.name,
        recipe.options(animated: false),
      );
      codec = await editorCodec(result, maxSide: 1024);
      nextFrame = (await codec.getNextFrame()).image;
      if (!mounted) {
        nextFrame.dispose();
        return;
      }
      final replaced = frames.isNotEmpty ? frames.first : null;
      setState(() {
        activeBytes = result;
        if (frames.isEmpty) {
          frames.add(nextFrame!);
        } else {
          frames[0] = nextFrame!;
        }
        nextFrame = null;
        preparedKey = null;
        background = 'none';
        cutoutApplied = true;
        cutoutRunning = false;
      });
      replaced?.dispose();
      await updatePreview();
    } catch (e) {
      nextFrame?.dispose();
      if (mounted) {
        setState(() {
          cutoutRunning = false;
          failure = 'Cutout preview failed: ${userMessage(e)}';
        });
      }
    } finally {
      codec?.dispose();
    }
  }

  Future<void> revertCutout() async {
    if (!cutoutApplied || cutoutRunning || exporting) return;
    if (originalFrame == null) return;
    final replaced = frames.isNotEmpty ? frames.first : null;
    setState(() {
      activeBytes = widget.bytes;
      if (frames.isEmpty) {
        frames.add(originalFrame!.clone());
      } else {
        frames[0] = originalFrame!.clone();
      }
      preparedKey = null;
      cutoutApplied = false;
      failure = null;
    });
    replaced?.dispose();
    await updatePreview();
  }

  Future<void> save() async {
    if (preview == null || exporting || cutoutRunning) return;
    if (widget.textOnly && doc.texts.isEmpty) {
      setState(() => failure = 'Add text before saving this sticker.');
      return;
    }
    timeline.stop();
    playing = false;
    setState(() {
      exporting = true;
      failure = null;
      exportProgress = 0;
    });
    try {
      final media = await renderEditedMedia(
        activeBytes,
        cutoutApplied && !doc.transformed ? 'cutout-sticker.png' : widget.name,
        recipe,
        animated: widget.animated,
        tray: widget.tray,
        progress: (value) {
          if (mounted) setState(() => exportProgress = value);
        },
        cancelled: () => !mounted,
      );
      if (mounted) {
        Navigator.pop(
          context,
          EditedMedia(
            media.bytes,
            media.name,
            media.options,
            recipe: media.recipe,
            applyToAll: applyAll,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          failure = e.toString();
          exporting = false;
        });
      }
    }
  }

  KeyEventResult keyboard(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent || exporting || isTextEditingFocused()) {
      return KeyEventResult.ignored;
    }
    final modifier =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed,
        key = event.logicalKey;
    if (modifier && key == LogicalKeyboardKey.keyZ) {
      history(!HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (modifier && key == LogicalKeyboardKey.keyY) {
      history(false);
      return KeyEventResult.handled;
    }
    if (modifier && key == LogicalKeyboardKey.keyS) {
      save();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space && widget.animated) {
      play();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<Color?> pickColor(String title, Color current) {
    var draft =
        '#${current.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
    return showDialog<Color>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              children: [
                for (final color in [
                  Colors.white,
                  Colors.black,
                  Colors.red,
                  Colors.orange,
                  Colors.amber,
                  Colors.green,
                  Colors.teal,
                  Colors.blue,
                  Colors.purple,
                  Colors.pink,
                ])
                  IconButton(
                    tooltip:
                        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
                    onPressed: () => Navigator.pop(c, color),
                    icon: Icon(Icons.circle, color: color),
                  ),
              ],
            ),
            TextFormField(
              initialValue: draft,
              decoration: const InputDecoration(
                labelText: 'Hex color (#RRGGBB)',
              ),
              onChanged: (v) => draft = v,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(draft)) {
                Navigator.pop(
                  c,
                  Color(int.parse(draft.substring(1), radix: 16) | 0xff000000),
                );
              }
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  Future<void> color(bool stroke) async {
    if (selectedText < 0 || selectedText >= doc.texts.length) return;
    final layer = doc.texts[selectedText];
    final value = await pickColor(
      stroke ? 'Text outline color' : 'Text fill color',
      stroke ? layer.strokeColor : layer.color,
    );
    if (value != null && mounted) {
      change(() {
        if (stroke) {
          layer.strokeColor = value;
        } else {
          layer.color = value;
        }
      });
    }
  }

  Future<void> pickOutlineColor() async {
    final value = await pickColor('Sticker outline color', doc.outlineColor);
    if (value != null && mounted) {
      change(() => doc.outlineColor = value);
    }
  }

  Future<void> pickTextBackground() async {
    if (selectedText < 0 || selectedText >= doc.texts.length) return;
    final layer = doc.texts[selectedText];
    final value = await pickColor(
      'Text background color',
      layer.backgroundColor ?? Colors.black,
    );
    if (value != null && mounted) {
      change(() => layer.backgroundColor = value);
    }
  }

  Future<void> pickDrawColor() async {
    final value = await pickColor('Brush color', drawColor);
    if (value != null && mounted) setState(() => drawColor = value);
  }

  void addDecoration(String symbol) {
    final clean = symbol.trim();
    if (clean.isEmpty) return;
    change(() {
      doc.decorations.add(DecorationLayer(clean, const Offset(.5, .5), .18));
      selectedDecoration = doc.decorations.length - 1;
      tool = EditorTool.decorate;
    });
  }

  Future<void> customDecoration() async {
    var draft = '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add emoji or symbol'),
          content: TextFormField(
            autofocus: true,
            maxLength: 8,
            onChanged: (v) => setDialogState(() => draft = v),
            decoration: const InputDecoration(labelText: 'Emoji'),
            onFieldSubmitted: (s) {
              if (s.trim().isNotEmpty) Navigator.pop(context, s);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: draft.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, draft),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (value != null && mounted) addDecoration(value);
  }

  List<EditorTool> get tools => EditorTool.values
      .where(
        (t) =>
            (!widget.tray ||
                ![
                  EditorTool.background,
                  EditorTool.animation,
                  EditorTool.details,
                ].contains(t)) &&
            (widget.animated || t != EditorTool.animation),
      )
      .toList();
  IconData icon(EditorTool tool) => switch (tool) {
    EditorTool.move => Icons.pan_tool_outlined,
    EditorTool.crop => Icons.crop,
    EditorTool.freehand => Icons.gesture,
    EditorTool.text => Icons.text_fields,
    EditorTool.draw => Icons.brush,
    EditorTool.decorate => Icons.emoji_emotions_outlined,
    EditorTool.erase => Icons.auto_fix_normal,
    EditorTool.restore => Icons.healing,
    EditorTool.adjust => Icons.tune,
    EditorTool.effects => Icons.auto_awesome_outlined,
    EditorTool.background => Icons.layers_clear,
    EditorTool.animation => Icons.animation,
    EditorTool.details => Icons.info_outline,
  };
  String label(EditorTool tool) => switch (tool) {
    EditorTool.move => 'Move / zoom',
    EditorTool.crop => 'Crop',
    EditorTool.freehand => 'Freehand cut',
    EditorTool.text => 'Text',
    EditorTool.draw => 'Draw',
    EditorTool.decorate => 'Decorations',
    EditorTool.erase => 'Erase',
    EditorTool.restore => 'Restore',
    EditorTool.adjust => 'Adjust',
    EditorTool.effects => 'Effects',
    EditorTool.background => 'Background',
    EditorTool.animation => 'Animation',
    EditorTool.details => 'Sticker details',
  };
  void select(EditorTool value) {
    if (value == EditorTool.text && doc.texts.isEmpty) {
      text();
      return;
    }
    setState(() {
      tool = value;
      zoom = 1;
      pan = Offset.zero;
      loupeCanvasPoint = null;
      loupeLocalPoint = null;
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: keyboard,
    child: Scaffold(
      backgroundColor: const Color(0xff151d20),
      appBar: AppBar(
        title: Text(widget.tray ? 'Edit pack icon' : 'Edit sticker'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            onPressed: undo.isEmpty || exporting ? null : () => history(true),
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: redo.isEmpty || exporting ? null : () => history(false),
            icon: const Icon(Icons.redo),
          ),
          IconButton(
            tooltip: 'Compare original',
            onPressed: () => setState(() => compare = !compare),
            isSelected: compare,
            icon: const Icon(Icons.compare),
          ),
          if (MediaQuery.sizeOf(context).width < 480)
            IconButton.filled(
              tooltip: 'Use image',
              onPressed: exporting || preview == null ? null : save,
              icon: const Icon(Icons.check),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: FilledButton.icon(
                onPressed: exporting || preview == null ? null : save,
                icon: const Icon(Icons.check),
                label: Text(
                  exporting
                      ? '${(exportProgress * 100).round()}%'
                      : 'Use image',
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final canvas = Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final size = bounds.biggest;
                  final gestures = GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: () => setState(() {
                      zoom = 1;
                      pan = Offset.zero;
                    }),
                    onScaleStart: (details) {
                      baseZoom = zoom;
                      basePan = pan;
                      startFocal = details.localFocalPoint;
                      if (resizesImage &&
                          (tool == EditorTool.move ||
                              details.pointerCount > 1)) {
                        if (!gestureSaved) checkpoint();
                        gestureSaved = true;
                        baseImageScale = doc.imageScale;
                        baseImageOffset = doc.imageOffset;
                        startPoint = point(startFocal, size);
                      }
                      if (details.pointerCount > 1) {
                        setState(() {
                          loupeCanvasPoint = null;
                          loupeLocalPoint = null;
                        });
                        if (tool == EditorTool.text &&
                            selectedText >= 0 &&
                            selectedText < doc.texts.length) {
                          checkpoint();
                          final layer = doc.texts[selectedText];
                          baseLayerSize = layer.size;
                          baseLayerRotation = layer.rotation;
                          baseLayerPosition = layer.position;
                          startPoint = point(startFocal, size);
                        }
                        if (tool == EditorTool.decorate &&
                            selectedDecoration >= 0 &&
                            selectedDecoration < doc.decorations.length) {
                          checkpoint();
                          final layer = doc.decorations[selectedDecoration];
                          baseLayerSize = layer.size;
                          baseLayerRotation = layer.rotation;
                          baseLayerPosition = layer.position;
                          startPoint = point(startFocal, size);
                        }
                        return;
                      }
                      startPoint = point(startFocal, size);
                      if (usesLoupe) {
                        setState(() {
                          loupeCanvasPoint = Offset(
                            startPoint.dx.clamp(0, 1),
                            startPoint.dy.clamp(0, 1),
                          );
                          loupeLocalPoint = startFocal;
                        });
                      }
                      startCrop = doc.crop;
                      cropCorner = -1;
                      if (tool == EditorTool.crop) {
                        final corners = [
                          doc.crop.topLeft,
                          doc.crop.topRight,
                          doc.crop.bottomRight,
                          doc.crop.bottomLeft,
                        ];
                        for (var i = 0; i < corners.length; i++) {
                          if ((corners[i] - startPoint).distance < .08) {
                            cropCorner = i;
                          }
                        }
                      }
                      if (tool == EditorTool.freehand) {
                        lassoDraft = [startPoint];
                      }
                      if (tool == EditorTool.draw) {
                        checkpoint();
                        doc.drawings.add(
                          DrawStroke([startPoint], drawWidth, drawColor),
                        );
                      }
                      if ([
                        EditorTool.erase,
                        EditorTool.restore,
                      ].contains(tool)) {
                        checkpoint();
                        doc.strokes.add(
                          InkStroke(
                            [startPoint],
                            brush,
                            tool == EditorTool.restore,
                          ),
                        );
                      }
                      if (tool == EditorTool.decorate &&
                          doc.decorations.isNotEmpty) {
                        checkpoint();
                        selectedDecoration = doc.decorations.indexWhere(
                          (d) => (d.position - startPoint).distance < .25,
                        );
                        if (selectedDecoration < 0) {
                          selectedDecoration = doc.decorations.length - 1;
                        }
                        final layer = doc.decorations[selectedDecoration];
                        baseLayerSize = layer.size;
                        baseLayerRotation = layer.rotation;
                        baseLayerPosition = layer.position;
                      }
                      if (tool == EditorTool.text && doc.texts.isNotEmpty) {
                        checkpoint();
                        selectedText = doc.texts.indexWhere(
                          (t) => (t.position - startPoint).distance < .25,
                        );
                        if (selectedText < 0) {
                          selectedText = doc.texts.length - 1;
                        }
                        final layer = doc.texts[selectedText];
                        baseLayerSize = layer.size;
                        baseLayerRotation = layer.rotation;
                        baseLayerPosition = layer.position;
                      }
                    },
                    onScaleUpdate: (details) {
                      setState(() {
                        if (details.pointerCount > 1 &&
                            tool == EditorTool.text &&
                            selectedText >= 0 &&
                            selectedText < doc.texts.length) {
                          final layer = doc.texts[selectedText];
                          final p = point(details.localFocalPoint, size);
                          final delta = p - startPoint;
                          layer.position = Offset(
                            (baseLayerPosition.dx + delta.dx).clamp(0.0, 1.0),
                            (baseLayerPosition.dy + delta.dy).clamp(0.0, 1.0),
                          );
                          layer.size = (baseLayerSize * details.scale).clamp(
                            18 / 512,
                            140 / 512,
                          );
                          final degrees =
                              baseLayerRotation +
                              details.rotation * 180 / math.pi;
                          layer.rotation =
                              (((degrees + 180) % 360 + 360) % 360) - 180;
                          return;
                        }
                        if (details.pointerCount > 1 &&
                            tool == EditorTool.decorate &&
                            selectedDecoration >= 0 &&
                            selectedDecoration < doc.decorations.length) {
                          final layer = doc.decorations[selectedDecoration];
                          final p = point(details.localFocalPoint, size);
                          final delta = p - startPoint;
                          layer.position = Offset(
                            (baseLayerPosition.dx + delta.dx).clamp(0.0, 1.0),
                            (baseLayerPosition.dy + delta.dy).clamp(0.0, 1.0),
                          );
                          layer.size = (baseLayerSize * details.scale).clamp(
                            32 / 512,
                            240 / 512,
                          );
                          final degrees =
                              baseLayerRotation +
                              details.rotation * 180 / math.pi;
                          layer.rotation =
                              (((degrees + 180) % 360 + 360) % 360) - 180;
                          return;
                        }
                        // A finger left over from a pinch moves nothing.
                        if (resizesImage &&
                            pinched &&
                            details.pointerCount == 1) {
                          return;
                        }
                        if (tool == EditorTool.move ||
                            resizesImage && details.pointerCount > 1) {
                          pinchImage(
                            startPoint,
                            point(details.localFocalPoint, size),
                            details.pointerCount > 1 ? details.scale : 1,
                          );
                          updatePreview();
                          return;
                        }
                        if (details.pointerCount > 1) {
                          zoom = (baseZoom * details.scale).clamp(1, 6);
                          pan = basePan + details.localFocalPoint - startFocal;
                          loupeCanvasPoint = null;
                          loupeLocalPoint = null;
                          return;
                        }
                        final p = point(details.localFocalPoint, size);
                        final clamped = Offset(
                          p.dx.clamp(0, 1),
                          p.dy.clamp(0, 1),
                        );
                        if (usesLoupe) {
                          loupeCanvasPoint = clamped;
                          loupeLocalPoint = details.localFocalPoint;
                        }
                        if (tool == EditorTool.freehand) {
                          lassoDraft.add(clamped);
                        }
                        if (tool == EditorTool.draw &&
                            doc.drawings.isNotEmpty) {
                          doc.drawings.last.points.add(clamped);
                        }
                        if ([
                              EditorTool.erase,
                              EditorTool.restore,
                            ].contains(tool) &&
                            doc.strokes.isNotEmpty) {
                          doc.strokes.last.points.add(clamped);
                        }
                        if (tool == EditorTool.decorate &&
                            selectedDecoration >= 0 &&
                            selectedDecoration < doc.decorations.length) {
                          doc.decorations[selectedDecoration].position =
                              dragged(p - startPoint);
                        }
                        if (tool == EditorTool.text && selectedText >= 0) {
                          doc.texts[selectedText].position = dragged(
                            p - startPoint,
                          );
                        }
                        if (tool == EditorTool.crop) {
                          if (cropCorner < 0) {
                            final delta = p - startPoint;
                            final left = (startCrop.left + delta.dx).clamp(
                                  0.0,
                                  1 - startCrop.width,
                                ),
                                top = (startCrop.top + delta.dy).clamp(
                                  0.0,
                                  1 - startCrop.height,
                                );
                            doc.crop = Rect.fromLTWH(
                              left,
                              top,
                              startCrop.width,
                              startCrop.height,
                            );
                          } else {
                            final left = [0, 3].contains(cropCorner)
                                ? p.dx.clamp(0.0, startCrop.right - .1)
                                : startCrop.left;
                            final right = [1, 2].contains(cropCorner)
                                ? p.dx.clamp(startCrop.left + .1, 1.0)
                                : startCrop.right;
                            final top = [0, 1].contains(cropCorner)
                                ? p.dy.clamp(0.0, startCrop.bottom - .1)
                                : startCrop.top;
                            final bottom = [2, 3].contains(cropCorner)
                                ? p.dy.clamp(startCrop.top + .1, 1.0)
                                : startCrop.bottom;
                            doc.crop = Rect.fromLTRB(left, top, right, bottom);
                          }
                        }
                      });
                    },
                    onScaleEnd: (_) {
                      final points = lassoDraft;
                      setState(() {
                        loupeCanvasPoint = null;
                        loupeLocalPoint = null;
                        if (tool == EditorTool.freehand) lassoDraft = [];
                      });
                      if (tool != EditorTool.freehand) return;
                      // Pinch gestures draw nothing; only a single-finger loop is kept.
                      if (points.length < 3) return;
                      checkpoint();
                      if (!doc.addLasso(points)) {
                        undo.removeLast();
                        return;
                      }
                      setState(() {});
                      updatePreview();
                    },
                    child: ClipRect(
                      child: CustomPaint(
                        size: size,
                        painter: ViewportPainter(
                          compare &&
                                  (originalFrame != null || frames.isNotEmpty)
                              ? (originalFrame ?? frames[frameIndex])
                              : preview,
                          compare ? EditDocument() : doc,
                          tool == EditorTool.crop,
                          pan,
                          zoom,
                          selectedText,
                          tool == EditorTool.text,
                          lassoDraft,
                          compare ? null : loupeCanvasPoint,
                          loupeLocalPoint,
                          tool == EditorTool.draw
                              ? drawWidth
                              : [
                                  EditorTool.erase,
                                  EditorTool.restore,
                                ].contains(tool)
                              ? brush
                              : null,
                          tool == EditorTool.decorate
                              ? selectedDecoration
                              : null,
                        ),
                        child: preview == null
                            ? Center(
                                child: failure == null
                                    ? const CircularProgressIndicator()
                                    : Text(
                                        failure!,
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                              )
                            : null,
                      ),
                    ),
                  );
                  return Listener(
                    onPointerDown: (_) => pointerDown(),
                    onPointerUp: (_) => pointers--,
                    onPointerCancel: (_) => pointers--,
                    child: gestures,
                  );
                },
              ),
            );
            final toolbar = SingleChildScrollView(
              scrollDirection: wide ? Axis.vertical : Axis.horizontal,
              child: Flex(
                direction: wide ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                children: tools
                    .map(
                      (t) => Padding(
                        padding: const EdgeInsets.all(3),
                        child: IconButton.filledTonal(
                          tooltip: label(t),
                          isSelected: tool == t,
                          style: tool == t
                              ? IconButton.styleFrom(
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .primaryContainer,
                                )
                              : IconButton.styleFrom(
                                  backgroundColor: Colors.transparent,
                                ),
                          onPressed: exporting ? null : () => select(t),
                          icon: Icon(icon(t)),
                        ),
                      ),
                    )
                    .toList(),
              ),
            );
            final controls = Material(
              color: Theme.of(context).colorScheme.surface,
              child: Container(
                width: wide ? 300 : double.infinity,
                constraints: BoxConstraints(
                  maxHeight: wide ? double.infinity : 210,
                ),
                padding: const EdgeInsets.all(12),
                child: SingleChildScrollView(child: panel()),
              ),
            );
            return Column(
              children: [
                if (exporting)
                  LinearProgressIndicator(
                    value: exportProgress == 0 ? null : exportProgress,
                  ),
                if (failure != null)
                  MaterialBanner(
                    content: Text(failure!),
                    actions: [
                      TextButton(
                        onPressed: () => setState(() => failure = null),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                Expanded(
                  child: wide
                      ? Row(
                          children: [
                            toolbar,
                            quickLayerGestures(canvas),
                            controls,
                          ],
                        )
                      : Column(
                          children: [
                            quickLayerGestures(canvas),
                            controls,
                            Material(child: toolbar),
                          ],
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
