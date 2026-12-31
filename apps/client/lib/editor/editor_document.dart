import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';

enum CropShape { rectangle, circle, rounded, heart, star }

class InkStroke {
  final List<Offset> points;
  final double width;
  final bool restore;
  InkStroke(this.points, this.width, this.restore);
}

class DrawStroke {
  final List<Offset> points;
  final double width;
  final Color color;
  DrawStroke(this.points, this.width, this.color);
  DrawStroke copy() => DrawStroke([...points], width, color);
}

class DecorationLayer {
  String symbol;
  Offset position;
  double size, rotation;
  DecorationLayer(this.symbol, this.position, this.size, {this.rotation = 0});
  DecorationLayer copy() =>
      DecorationLayer(symbol, position, size, rotation: rotation);
}

enum TextFontStyle { bold, classic, serif, mono, italic }

class TextLayer {
  String text;
  Offset position;
  double size, rotation, strokeWidth;
  Color color, strokeColor;
  Color? backgroundColor;
  TextFontStyle fontStyle;
  TextAlign align;
  TextLayer(
    this.text,
    this.position,
    this.size, {
    this.rotation = 0,
    this.strokeWidth = 5,
    this.color = Colors.white,
    this.strokeColor = const Color(0xff111827),
    this.backgroundColor,
    this.fontStyle = TextFontStyle.bold,
    this.align = TextAlign.center,
  });
  TextLayer copy() => TextLayer(
    text,
    position,
    size,
    rotation: rotation,
    strokeWidth: strokeWidth,
    color: color,
    strokeColor: strokeColor,
    backgroundColor: backgroundColor,
    fontStyle: fontStyle,
    align: align,
  );
}

class EditDocument {
  int rotation = 0;
  bool flipX = false, flipY = false;
  Rect crop = const Rect.fromLTWH(0, 0, 1, 1);
  CropShape cropShape = CropShape.rectangle;
  double brightness = 0,
      contrast = 1,
      saturation = 1,
      warmth = 0,
      tint = 0,
      sharpen = 0,
      imageScale = 1,
      padding = .12,
      outlineWidth = 6;
  Color outlineColor = Colors.white;
  Offset imageOffset = Offset.zero;
  bool grayscale = false,
      removeLightBackground = false,
      autoFit = false,
      outline = false,
      shadow = false,
      cleanup = true;
  double threshold = 238, feather = 14, speckle = 24;
  List<InkStroke> strokes = [];
  List<DrawStroke> drawings = [];
  List<TextLayer> texts = [];
  List<DecorationLayer> decorations = [];

  /// Freehand outlines in canvas coordinates; everything outside them is cut away.
  List<List<Offset>> lasso = [];
  EditDocument copy() => EditDocument()
    ..rotation = rotation
    ..flipX = flipX
    ..flipY = flipY
    ..crop = crop
    ..cropShape = cropShape
    ..brightness = brightness
    ..contrast = contrast
    ..saturation = saturation
    ..warmth = warmth
    ..tint = tint
    ..sharpen = sharpen
    ..imageScale = imageScale
    ..imageOffset = imageOffset
    ..padding = padding
    ..outlineWidth = outlineWidth
    ..outlineColor = outlineColor
    ..grayscale = grayscale
    ..removeLightBackground = removeLightBackground
    ..autoFit = autoFit
    ..outline = outline
    ..shadow = shadow
    ..cleanup = cleanup
    ..threshold = threshold
    ..feather = feather
    ..speckle = speckle
    ..strokes = strokes
        .map((s) => InkStroke([...s.points], s.width, s.restore))
        .toList()
    ..drawings = drawings.map((s) => s.copy()).toList()
    ..texts = texts.map((t) => t.copy()).toList()
    ..decorations = decorations.map((d) => d.copy()).toList()
    ..lasso = lasso.map((loop) => [...loop]).toList();

  /// Changes when the photo is turned, mirrored or cut, which renumbers the people in it.
  Object get framing => (
    rotation,
    flipX,
    flipY,
    crop,
    cropShape,
    imageScale,
    imageOffset,
    lasso.length,
  );
  bool get transformed =>
      rotation != 0 ||
      flipX ||
      flipY ||
      crop != const Rect.fromLTWH(0, 0, 1, 1) ||
      cropShape != CropShape.rectangle ||
      brightness != 0 ||
      contrast != 1 ||
      saturation != 1 ||
      warmth != 0 ||
      tint != 0 ||
      sharpen != 0 ||
      imageScale != 1 ||
      imageOffset != Offset.zero ||
      grayscale ||
      removeLightBackground ||
      autoFit ||
      outline ||
      shadow ||
      strokes.isNotEmpty ||
      drawings.isNotEmpty ||
      lasso.isNotEmpty ||
      texts.isNotEmpty ||
      decorations.isNotEmpty;

  /// Adds a closed freehand outline; ignores accidental taps and tiny scribbles.
  bool addLasso(List<Offset> points) {
    if (points.length < 3) return false;
    var area = 0.0;
    for (var i = 0; i < points.length; i++) {
      final a = points[i], b = points[(i + 1) % points.length];
      area += a.dx * b.dy - b.dx * a.dy;
    }
    if (area.abs() < .0005) return false;
    // One winding direction so overlapping outlines merge instead of cancelling out.
    lasso.add(area < 0 ? points.reversed.toList() : [...points]);
    return true;
  }

  String get pixelSignature =>
      '$removeLightBackground/$threshold/$feather/$cleanup/$speckle/$autoFit/$sharpen';
  void preset(String name) {
    if (name == 'Meme cutout') {
      removeLightBackground = true;
      threshold = 232;
      feather = 18;
      speckle = 36;
      cleanup = true;
      autoFit = true;
      outline = true;
      if (texts.isEmpty) {
        texts.add(TextLayer('TEXT', const Offset(.5, .84), .125));
      }
    }
    if (name == 'Soft shadow') {
      autoFit = true;
      padding = .14;
      shadow = true;
    }
    if (name == 'Bold outline') {
      removeLightBackground = true;
      threshold = 236;
      feather = 10;
      cleanup = true;
      autoFit = true;
      outline = true;
    }
  }
}

class EditorRecipe {
  final EditDocument document;
  final String background, emojis, accessibilityText;
  final double trimStart, trimEnd, quality;
  // Null when a saved sticker is opened again: the editor keeps its own rate.
  final double? fps;
  final bool optimize, animatedCompress, includeEmptyMetadata;
  // White border of a People cutout, in sticker pixels.
  final int personBorderWidth;
  // Which people of a People cutout to keep, counted from the left. Empty keeps all.
  final List<int> people;
  EditorRecipe({
    required this.document,
    this.background = 'none',
    this.personBorderWidth = 0,
    this.people = const [],
    this.emojis = '',
    this.accessibilityText = '',
    this.trimStart = 0,
    this.trimEnd = 10,
    this.fps,
    this.quality = 82,
    this.optimize = false,
    this.animatedCompress = true,
    this.includeEmptyMetadata = false,
  });

  /// The same edits for another photo, where other people are in the picture.
  EditorRecipe forOtherPhotos() => copy(people: const []);
  EditorRecipe copy({List<int>? people}) => EditorRecipe(
    document: document.copy(),
    background: background,
    personBorderWidth: personBorderWidth,
    people: people ?? this.people,
    emojis: emojis,
    accessibilityText: accessibilityText,
    trimStart: trimStart,
    trimEnd: trimEnd,
    fps: fps,
    quality: quality,
    optimize: optimize,
    animatedCompress: animatedCompress,
    includeEmptyMetadata: includeEmptyMetadata,
  );
  Json options({
    required bool animated,
    bool tray = false,
    bool baked = false,
  }) => {
    'backgroundRemovalMode': tray || animated ? 'none' : background,
    if (!tray && !animated && background == 'person')
      'personBorderWidth': personBorderWidth,
    if (!tray && !animated && background == 'person' && people.isNotEmpty)
      'people': people.join(','),
    'backgroundRemovalThreshold': document.threshold.round(),
    'backgroundRemovalFeather': document.feather.round(),
    'backgroundRemovalCleanupSpeckles': document.cleanup,
    'backgroundRemovalSpeckleSize': document.speckle.round(),
    if (includeEmptyMetadata || emojis.trim().isNotEmpty)
      'emojis': emojis
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .take(3)
          .toList(),
    if (includeEmptyMetadata || accessibilityText.trim().isNotEmpty)
      'accessibilityText': accessibilityText.trim(),
    if (!animated && optimize && !tray) 'staticQuality': quality.round(),
    if (animated && !tray) ...{
      // Baked frames already have the trim and frame rate; sending them would
      // make the server sample a second time and drop frames.
      if (!baked) ...{
        'animatedTrimStart': trimStart,
        'animatedTrimEnd': trimEnd,
        'animatedFrameRate': (fps ?? 15).round(),
      },
      if (animatedCompress) 'animatedQuality': quality.round(),
    },
  };
}

class EditedMedia {
  final Uint8List bytes;
  final String name;
  final Json options;
  final EditorRecipe? recipe;
  final bool applyToAll;
  EditedMedia(
    this.bytes,
    this.name,
    this.options, {
    this.recipe,
    this.applyToAll = false,
  });
}

class SampledFrame {
  final int index, centiseconds;
  const SampledFrame(this.index, this.centiseconds);
}

class AnimationTiming {
  final List<int> durations;
  late final List<int> ends = () {
    var total = 0;
    return durations
        .map((duration) => total += duration <= 0 ? 100 : duration)
        .toList();
  }();
  AnimationTiming(this.durations);
  double get seconds => ends.isEmpty ? 0 : ends.last / 1000;
  int frameAt(double seconds) {
    var lo = 0, hi = ends.length - 1;
    final ms = (seconds * 1000).floor();
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (ms < ends[mid]) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  List<SampledFrame> sample(double start, double end, int fps) {
    if (durations.isEmpty ||
        fps < 1 ||
        fps > 30 ||
        start < 0 ||
        end <= start ||
        end > seconds + .001 ||
        end - start > 10.001) {
      throw const FormatException(
        'Choose a valid animation trim of up to 10 seconds',
      );
    }
    final total = ((end - start) * 100).round().clamp(1, 1000);
    final frames = <SampledFrame>[];
    for (var i = 0; ; i++) {
      final from = (i * 100 / fps).round();
      if (from >= total) break;
      final to = ((i + 1) * 100 / fps).round().clamp(0, total);
      if (to <= from) continue;
      // Take the frame shown mid-step: whole-millisecond frame edges drift
      // around the steps.
      final middle = start + (from + to) / 200;
      final index = frameAt(middle), duration = to - from;
      if (frames.isNotEmpty && frames.last.index == index) {
        final previous = frames.removeLast();
        frames.add(SampledFrame(index, previous.centiseconds + duration));
      } else {
        frames.add(SampledFrame(index, duration));
      }
    }
    if (frames.length == 1 && total >= 2) {
      final first = frames.removeLast();
      frames.add(SampledFrame(first.index, total ~/ 2));
      frames.add(SampledFrame(first.index, total - total ~/ 2));
    }
    return frames;
  }
}
