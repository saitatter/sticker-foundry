import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'editor_document.dart';

Path cropShapePath(CropShape shape, Rect rect) {
  switch (shape) {
    case CropShape.rectangle:
      return Path()..addRect(rect);
    case CropShape.circle:
      return Path()..addOval(rect);
    case CropShape.rounded:
      return Path()..addRRect(
        RRect.fromRectAndRadius(
          rect,
          Radius.circular(math.min(rect.width, rect.height) * .22),
        ),
      );
    case CropShape.heart:
      final w = rect.width, h = rect.height, l = rect.left, t = rect.top;
      return Path()
        ..moveTo(l + w * .5, t + h * .28)
        ..cubicTo(
          l + w * .5,
          t + h * .05,
          l + w * .05,
          t + h * .02,
          l + w * .05,
          t + h * .34,
        )
        ..cubicTo(
          l + w * .05,
          t + h * .62,
          l + w * .34,
          t + h * .78,
          l + w * .5,
          t + h * .96,
        )
        ..cubicTo(
          l + w * .66,
          t + h * .78,
          l + w * .95,
          t + h * .62,
          l + w * .95,
          t + h * .34,
        )
        ..cubicTo(
          l + w * .95,
          t + h * .02,
          l + w * .5,
          t + h * .05,
          l + w * .5,
          t + h * .28,
        )
        ..close();
    case CropShape.star:
      final cx = rect.center.dx, cy = rect.center.dy;
      final rx = rect.width / 2, ry = rect.height / 2;
      final path = Path();
      for (var i = 0; i < 10; i++) {
        final angle = -math.pi / 2 + i * math.pi / 5;
        final factor = i.isEven ? 1.0 : .42;
        final x = cx + math.cos(angle) * rx * factor;
        final y = cy + math.sin(angle) * ry * factor;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      return path..close();
  }
}

class MediaPainter extends CustomPainter {
  final ui.Image source;
  final EditDocument doc;
  final bool cropOverlay;
  final int? selected, selectedDecoration;
  final List<Offset> lassoDraft;
  MediaPainter(
    this.source,
    this.doc,
    this.cropOverlay,
    this.selected, [
    this.lassoDraft = const [],
    this.selectedDecoration,
  ]);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    final s = doc.grayscale ? 0.0 : doc.saturation,
        c = doc.contrast,
        b = (doc.brightness + (1 - c) / 2) * 255;
    final r = .2126 * (1 - s), g = .7152 * (1 - s), bl = .0722 * (1 - s);
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..colorFilter = ColorFilter.matrix([
        (r + s) * c,
        g * c,
        bl * c,
        0,
        b + doc.warmth * 30,
        r * c,
        (g + s) * c,
        bl * c,
        0,
        b + doc.tint * 30,
        r * c,
        g * c,
        (bl + s) * c,
        0,
        b - doc.warmth * 30,
        0,
        0,
        0,
        1,
        0,
      ]);
    final fit = applyBoxFit(
      BoxFit.contain,
      Size(source.width.toDouble(), source.height.toDouble()),
      size,
    );
    final fitRect = Alignment.center.inscribe(fit.destination, rect);
    final scale = doc.imageScale * (doc.autoFit ? 1 - doc.padding * 2 : 1);
    final target = Rect.fromCenter(
      center:
          fitRect.center +
          Offset(
            doc.imageOffset.dx * size.width,
            doc.imageOffset.dy * size.height,
          ),
      width: fitRect.width * scale,
      height: fitRect.height * scale,
    );
    void original() {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      if (doc.flipX || doc.flipY) {
        canvas.scale(doc.flipX ? -1 : 1, doc.flipY ? -1 : 1);
      }
      canvas.rotate(doc.rotation * math.pi / 2);
      canvas.translate(-size.width / 2, -size.height / 2);
      canvas.drawImageRect(
        source,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        target,
        paint,
      );
      canvas.restore();
    }

    void subject() {
      canvas.saveLayer(rect, Paint());
      original();
      if (doc.cropShape != CropShape.rectangle) {
        final cropRect = Rect.fromLTRB(
          doc.crop.left * size.width,
          doc.crop.top * size.height,
          doc.crop.right * size.width,
          doc.crop.bottom * size.height,
        );
        canvas.drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addRect(rect),
            cropShapePath(doc.cropShape, cropRect),
          ),
          Paint()..blendMode = BlendMode.clear,
        );
      }
      if (doc.lasso.isNotEmpty) {
        final keep = Path();
        for (final loop in doc.lasso) {
          keep.addPolygon([
            for (final p in loop) Offset(p.dx * size.width, p.dy * size.height),
          ], true);
        }
        canvas.drawPath(
          Path.combine(PathOperation.difference, Path()..addRect(rect), keep),
          Paint()..blendMode = BlendMode.clear,
        );
      }
      for (final stroke in doc.strokes) {
        if (stroke.points.isEmpty) continue;
        final path = Path()
          ..moveTo(
            stroke.points.first.dx * size.width,
            stroke.points.first.dy * size.height,
          );
        for (final p in stroke.points.skip(1)) {
          path.lineTo(p.dx * size.width, p.dy * size.height);
        }
        if (stroke.points.length == 1) {
          path.lineTo(
            stroke.points.first.dx * size.width + .01,
            stroke.points.first.dy * size.height,
          );
        }
        final width = stroke.width * size.width;
        if (stroke.restore) {
          final mask = Path();
          for (final p in stroke.points) {
            mask.addOval(
              Rect.fromCircle(
                center: Offset(p.dx * size.width, p.dy * size.height),
                radius: width / 2,
              ),
            );
          }
          canvas.save();
          canvas.clipPath(mask);
          original();
          canvas.restore();
        } else {
          canvas.drawPath(
            path,
            Paint()
              ..blendMode = BlendMode.clear
              ..style = PaintingStyle.stroke
              ..strokeWidth = width
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
      }
      canvas.restore();
    }

    if (doc.shadow) {
      canvas.saveLayer(
        rect,
        Paint()
          ..colorFilter = const ColorFilter.mode(
            Color(0x66000000),
            BlendMode.srcIn,
          )
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: size.width * .015,
            sigmaY: size.width * .015,
          ),
      );
      canvas.save();
      canvas.translate(size.width * .012, size.height * .018);
      subject();
      canvas.restore();
      canvas.restore();
    }
    if (doc.outline) {
      canvas.saveLayer(
        rect,
        Paint()
          ..colorFilter = ColorFilter.mode(doc.outlineColor, BlendMode.srcIn)
          ..imageFilter = ui.ImageFilter.dilate(
            radiusX: doc.outlineWidth * size.width / 512,
            radiusY: doc.outlineWidth * size.height / 512,
          ),
      );
      subject();
      canvas.restore();
    }
    subject();
    for (final stroke in doc.drawings) {
      if (stroke.points.isEmpty) continue;
      final path = Path()
        ..moveTo(
          stroke.points.first.dx * size.width,
          stroke.points.first.dy * size.height,
        );
      for (final p in stroke.points.skip(1)) {
        path.lineTo(p.dx * size.width, p.dy * size.height);
      }
      if (stroke.points.length == 1) {
        path.lineTo(
          stroke.points.first.dx * size.width + .01,
          stroke.points.first.dy * size.height,
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke.width * size.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    for (var i = 0; i < doc.decorations.length; i++) {
      final item = doc.decorations[i];
      final position = Offset(
        item.position.dx * size.width,
        item.position.dy * size.height,
      );
      final painter = TextPainter(
        text: TextSpan(
          text: item.symbol,
          style: TextStyle(fontSize: item.size * size.width, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(position.dx, position.dy);
      canvas.rotate(item.rotation * math.pi / 180);
      final origin = -Offset(painter.width / 2, painter.height / 2);
      painter.paint(canvas, origin);
      if (selectedDecoration == i) {
        canvas.drawRect(
          origin & painter.size,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = Colors.tealAccent
            ..strokeWidth = 1,
        );
      }
      canvas.restore();
    }
    for (var i = 0; i < doc.texts.length; i++) {
      final text = doc.texts[i],
          position = Offset(
            text.position.dx * size.width,
            text.position.dy * size.height,
          );
      final fontSize = text.size * size.width;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = text.strokeWidth * size.width / 512
        ..color = text.strokeColor;
      final style = switch (text.fontStyle) {
        TextFontStyle.bold => TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          height: 1.05,
        ),
        TextFontStyle.classic => TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
          height: 1.05,
        ),
        TextFontStyle.serif => TextStyle(
          fontSize: fontSize,
          fontFamily: 'serif',
          fontWeight: FontWeight.w700,
          height: 1.05,
        ),
        TextFontStyle.mono => TextStyle(
          fontSize: fontSize,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w700,
          height: 1.05,
        ),
        TextFontStyle.italic => TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
          height: 1.05,
        ),
      };
      final outline = TextPainter(
        text: TextSpan(
          text: text.text,
          style: style.copyWith(foreground: stroke),
        ),
        textAlign: text.align,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * .92);
      final fill = TextPainter(
        text: TextSpan(
          text: text.text,
          style: style.copyWith(color: text.color),
        ),
        textAlign: text.align,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * .92);
      canvas.save();
      canvas.translate(position.dx, position.dy);
      canvas.rotate(text.rotation * math.pi / 180);
      final origin = -Offset(fill.width / 2, fill.height / 2);
      if (text.backgroundColor != null) {
        final padX = fontSize * .32, padY = fontSize * .18;
        final bgRect = Rect.fromLTWH(
          origin.dx - padX,
          origin.dy - padY,
          fill.width + padX * 2,
          fill.height + padY * 2,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(bgRect, Radius.circular(fontSize * .24)),
          Paint()..color = text.backgroundColor!,
        );
      }
      if (text.strokeWidth > 0) outline.paint(canvas, origin);
      fill.paint(canvas, origin);
      if (selected == i) {
        canvas.drawRect(
          origin & fill.size,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = Colors.tealAccent
            ..strokeWidth = 1,
        );
      }
      canvas.restore();
    }
    if (lassoDraft.length > 1) {
      final outline = Path()
        ..addPolygon([
          for (final p in lassoDraft)
            Offset(p.dx * size.width, p.dy * size.height),
        ], true);
      canvas.drawPath(
        outline,
        Paint()
          ..color = Colors.black54
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        outline,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (cropOverlay) {
      final crop = Rect.fromLTRB(
        doc.crop.left * size.width,
        doc.crop.top * size.height,
        doc.crop.right * size.width,
        doc.crop.bottom * size.height,
      );
      final shape = cropShapePath(doc.cropShape, crop);
      canvas.drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(rect), shape),
        Paint()..color = Colors.black54,
      );
      if (doc.cropShape != CropShape.rectangle) {
        canvas.drawRect(
          crop,
          Paint()
            ..color = Colors.white38
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      canvas.drawPath(
        shape,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      for (final p in [
        crop.topLeft,
        crop.topRight,
        crop.bottomLeft,
        crop.bottomRight,
      ]) {
        canvas.drawCircle(p, 6, Paint()..color = Colors.tealAccent);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class ViewportPainter extends CustomPainter {
  final ui.Image? source;
  final EditDocument doc;
  final bool crop, text;
  final Offset pan;
  final double zoom;
  final int selected;
  final List<Offset> lassoDraft;
  final Offset? loupePoint, loupeScreenPoint;
  final double? loupeBrush;
  final int? selectedDecoration;
  ViewportPainter(
    this.source,
    this.doc,
    this.crop,
    this.pan,
    this.zoom,
    this.selected,
    this.text, [
    this.lassoDraft = const [],
    this.loupePoint,
    this.loupeScreenPoint,
    this.loupeBrush,
    this.selectedDecoration,
  ]);

  static Offset loupeCenter(Size viewport, Offset? pointer, double radius) {
    const margin = 14.0;
    final avoidLeft =
        pointer != null &&
        pointer.dx < radius * 2 + margin * 2 &&
        pointer.dy < radius * 2 + margin * 2;
    return Offset(
      avoidLeft ? viewport.width - radius - margin : radius + margin,
      radius + margin,
    );
  }

  void _paintCheckerboard(Canvas canvas, double side) {
    for (double y = 0; y < side; y += 16) {
      for (double x = 0; x < side; x += 16) {
        canvas.drawRect(
          Rect.fromLTWH(x, y, 16, 16),
          Paint()
            ..color = ((x / 16).floor() + (y / 16).floor()).isEven
                ? const Color(0xffdce4e3)
                : const Color(0xfff4f7f6),
        );
      }
    }
  }

  void _paintLoupe(Canvas canvas, Size size, double side) {
    final target = loupePoint;
    if (target == null || source == null) return;
    final radius = (math.min(size.width, size.height) * .16).clamp(44.0, 64.0);
    final center = loupeCenter(size, loupeScreenPoint, radius);
    final loupeZoom = math.max(2.4, zoom * 1.8);
    final oval = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center + const Offset(0, 2),
      radius + 1,
      Paint()
        ..color = Colors.black45
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.save();
    canvas.clipPath(Path()..addOval(oval));
    canvas.drawRect(oval, Paint()..color = const Color(0xff151d20));
    canvas.translate(
      center.dx - target.dx * side * loupeZoom,
      center.dy - target.dy * side * loupeZoom,
    );
    canvas.scale(loupeZoom);
    _paintCheckerboard(canvas, side);
    MediaPainter(
      source!,
      doc,
      false,
      null,
      lassoDraft,
    ).paint(canvas, Size.square(side));
    canvas.restore();

    if (loupeBrush != null) {
      final brushRadius = (loupeBrush! * side * loupeZoom / 2).clamp(
        3.0,
        radius - 4,
      );
      canvas.drawCircle(
        center,
        brushRadius,
        Paint()
          ..color = Colors.black54
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      canvas.drawCircle(
        center,
        brushRadius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    } else {
      for (final pass in const [(Colors.black54, 3.0), (Colors.white, 1.5)]) {
        final p = Paint()
          ..color = pass.$1
          ..strokeWidth = pass.$2
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          center + const Offset(-8, 0),
          center + const Offset(8, 0),
          p,
        );
        canvas.drawLine(
          center + const Offset(0, -8),
          center + const Offset(0, 8),
          p,
        );
      }
    }
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (source == null) return;
    final side = math.min(size.width, size.height) * .90;
    canvas.save();
    canvas.translate(
      (size.width - side) / 2 + pan.dx,
      (size.height - side) / 2 + pan.dy,
    );
    canvas.translate(side / 2, side / 2);
    canvas.scale(zoom);
    canvas.translate(-side / 2, -side / 2);
    _paintCheckerboard(canvas, side);
    MediaPainter(
      source!,
      doc,
      crop,
      text ? selected : null,
      lassoDraft,
      selectedDecoration,
    ).paint(canvas, Size.square(side));
    canvas.restore();
    _paintLoupe(canvas, size, side);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
