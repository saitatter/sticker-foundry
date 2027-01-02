import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:sticker_foundry/editor/editor_painter.dart';
import 'package:sticker_foundry/editor/editor_renderer.dart';
import 'package:sticker_foundry/editor/image_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'animation sampling preserves variable timing and exact trimmed duration',
    () {
      final timing = AnimationTiming([100, 300, 200]);
      expect(timing.seconds, .6);
      expect([0.0, .099, .1, .399, .4, .6].map(timing.frameAt), [
        0,
        0,
        1,
        1,
        2,
        2,
      ]);
      final samples = timing.sample(.1, .6, 20);
      expect(samples.map((f) => f.index), [1, 2]);
      expect(samples.map((f) => f.centiseconds), [30, 20]);
      expect(() => timing.sample(.5, .1, 15), throwsFormatException);
      expect(() => timing.sample(0, .6, 0), throwsFormatException);
      expect(AnimationTiming([0, 100]).seconds, .2);
      final repeated = timing.sample(.1, .2, 15);
      expect(repeated.length, 2); // Preserve the animated upload contract.
      expect(repeated.fold<int>(0, (sum, f) => sum + f.centiseconds), 10);
    },
  );

  test(
    'batch recipes are independent snapshots and avoid applying trim twice',
    () {
      final doc = EditDocument()..preset('Meme cutout');
      final recipe = EditorRecipe(
        document: doc,
        trimStart: 2,
        trimEnd: 5,
        emojis: 'a,b,c,d',
        optimize: true,
        quality: 65,
      );
      final copy = recipe.copy();
      doc.texts.first.text = 'CHANGED';
      doc.strokes.add(InkStroke([Offset.zero], .1, false));
      expect(copy.document.texts.first.text, 'TEXT');
      expect(copy.document.strokes, isEmpty);
      expect(copy.document.autoFit && copy.document.outline, isTrue);
      expect(copy.options(animated: false)['staticQuality'], 65);
      final options = copy.options(animated: true, bakedDuration: 3);
      expect(options['animatedTrimStart'], 0);
      expect(options['animatedTrimEnd'], 3);
      expect(options['emojis'], ['a', 'b', 'c']);
      expect(
        copy.options(animated: false, tray: true).containsKey('staticQuality'),
        isFalse,
      );
    },
  );

  test('speckle cleanup removes isolated noise but keeps the main subject', () {
    final pixels = img.Image(width: 8, height: 8, numChannels: 4);
    img.fillRect(
      pixels,
      x1: 2,
      y1: 2,
      x2: 5,
      y2: 5,
      color: img.ColorRgba8(255, 0, 0, 255),
    );
    pixels.setPixelRgba(0, 0, 255, 0, 0, 255);
    cleanSpeckles(pixels, 24);
    expect(pixels.getPixel(0, 0).a, 0);
    expect(pixels.getPixel(3, 3).a, 255);
  });

  test(
    'cutout and auto-fit retain transparency while framing the subject',
    () async {
      final source = img.Image(width: 40, height: 20, numChannels: 4);
      img.fill(source, color: img.ColorRgba8(255, 255, 255, 255));
      img.fillRect(
        source,
        x1: 15,
        y1: 5,
        x2: 24,
        y2: 14,
        color: img.ColorRgba8(255, 0, 0, 255),
      );
      final codec = await editorCodec(
        Uint8List.fromList(img.encodePng(source)),
      );
      final frame = (await codec.getNextFrame()).image;
      final doc = EditDocument()
        ..removeLightBackground = true
        ..autoFit = true;
      final output = await renderEditorFrame(frame, doc, pixels: 64);
      final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
      final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
      expect(pixels.getPixel(0, 0).a, 0);
      expect(pixels.getPixel(32, 32).r, greaterThan(240));
      expect(pixels.getPixel(32, 32).a, 255);
      expect(pixels.getPixel(10, 32).a, greaterThan(240));
      output.dispose();
      frame.dispose();
      codec.dispose();
    },
  );

  test('freehand outlines ignore taps and keep one winding direction', () {
    final doc = EditDocument();
    expect(doc.addLasso([const Offset(.5, .5), const Offset(.6, .5)]), isFalse);
    // A scribble with no area is not a selection.
    expect(
      doc.addLasso([
        const Offset(.1, .1),
        const Offset(.2, .2),
        const Offset(.3, .3),
      ]),
      isFalse,
    );
    final square = [
      const Offset(.2, .2),
      const Offset(.8, .2),
      const Offset(.8, .8),
      const Offset(.2, .8),
    ];
    expect(doc.addLasso(square), isTrue);
    expect(doc.addLasso(square.reversed.toList()), isTrue);
    expect(doc.lasso[0], doc.lasso[1]);
    expect(doc.transformed, isTrue);
    final copy = doc.copy()..lasso.first.add(const Offset(0, 0));
    expect(doc.lasso.first.length, 4);
    expect(copy.lasso.first.length, 5);
  });

  test('freehand cut keeps only what is inside the outline', () async {
    final source = img.Image(width: 40, height: 40, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(255, 0, 0, 255));
    final codec = await editorCodec(Uint8List.fromList(img.encodePng(source)));
    final frame = (await codec.getNextFrame()).image;
    final doc = EditDocument()
      ..addLasso([
        const Offset(.25, .25),
        const Offset(.75, .25),
        const Offset(.75, .75),
        const Offset(.25, .75),
      ]);
    final output = await renderEditorFrame(frame, doc, pixels: 64);
    final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
    final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
    expect(pixels.getPixel(32, 32).a, 255);
    expect(pixels.getPixel(2, 2).a, 0);
    expect(pixels.getPixel(61, 32).a, 0);
    output.dispose();
    frame.dispose();
    codec.dispose();
  });

  test('crop shapes mask corners while keeping the center opaque', () async {
    final source = img.Image(width: 40, height: 40, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(40, 180, 120, 255));
    final codec = await editorCodec(Uint8List.fromList(img.encodePng(source)));
    final frame = (await codec.getNextFrame()).image;
    for (final shape in [
      CropShape.circle,
      CropShape.rounded,
      CropShape.heart,
      CropShape.star,
    ]) {
      final doc = EditDocument()..cropShape = shape;
      expect(doc.transformed, isTrue);
      expect(doc.copy().cropShape, shape);
      final output = await renderEditorFrame(frame, doc, pixels: 64);
      final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
      final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
      expect(pixels.getPixel(32, 32).a, 255, reason: 'center of $shape');
      expect(pixels.getPixel(1, 1).a, 0, reason: 'top-left corner of $shape');
      expect(pixels.getPixel(62, 62).a, 0, reason: 'bottom-right of $shape');
      output.dispose();
    }
    frame.dispose();
    codec.dispose();
  });

  test('horizontal and vertical flip mirror the rendered image', () async {
    final source = img.Image(width: 40, height: 40, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(0, 0, 0, 255));
    img.fillRect(
      source,
      x1: 0,
      y1: 0,
      x2: 19,
      y2: 19,
      color: img.ColorRgba8(255, 0, 0, 255),
    );
    final codec = await editorCodec(Uint8List.fromList(img.encodePng(source)));
    final frame = (await codec.getNextFrame()).image;

    final flippedX = await renderEditorFrame(
      frame,
      EditDocument()..flipX = true,
      pixels: 64,
    );
    final xBytes = await flippedX.toByteData(format: ui.ImageByteFormat.png);
    final xPixels = img.decodePng(xBytes!.buffer.asUint8List())!;
    expect(xPixels.getPixel(48, 16).r, greaterThan(240));
    expect(xPixels.getPixel(16, 16).r, lessThan(20));
    flippedX.dispose();

    final flippedY = await renderEditorFrame(
      frame,
      EditDocument()..flipY = true,
      pixels: 64,
    );
    final yBytes = await flippedY.toByteData(format: ui.ImageByteFormat.png);
    final yPixels = img.decodePng(yBytes!.buffer.asUint8List())!;
    expect(yPixels.getPixel(16, 48).r, greaterThan(240));
    expect(yPixels.getPixel(16, 16).r, lessThan(20));
    flippedY.dispose();

    frame.dispose();
    codec.dispose();
  });

  test('custom sticker outline color paints the chosen border color', () async {
    final source = img.Image(width: 64, height: 64, numChannels: 4);
    img.fillRect(
      source,
      x1: 20,
      y1: 20,
      x2: 43,
      y2: 43,
      color: img.ColorRgba8(0, 0, 255, 255),
    );
    final codec = await editorCodec(Uint8List.fromList(img.encodePng(source)));
    final frame = (await codec.getNextFrame()).image;
    final doc = EditDocument()
      ..outline = true
      ..outlineWidth = 16
      ..outlineColor = const ui.Color(0xffff0000);
    expect(doc.copy().outlineColor, const ui.Color(0xffff0000));
    final output = await renderEditorFrame(frame, doc, pixels: 64);
    final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
    final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
    expect(pixels.getPixel(32, 32).b, greaterThan(200));
    expect(pixels.getPixel(18, 32).r, greaterThan(200));
    expect(pixels.getPixel(18, 32).a, greaterThan(200));
    expect(pixels.getPixel(1, 1).a, 0);
    output.dispose();
    frame.dispose();
    codec.dispose();
  });

  test('magnifier loupe moves away from the top-left corner when covered', () {
    const viewport = ui.Size(400, 400);
    final normal = ViewportPainter.loupeCenter(
      viewport,
      const Offset(250, 250),
      50,
    );
    final shifted = ViewportPainter.loupeCenter(
      viewport,
      const Offset(40, 40),
      50,
    );
    expect(normal.dx, lessThan(100));
    expect(shifted.dx, greaterThan(300));
  });

  test(
    'viewport painter draws a zoomed loupe for freehand and brush edits',
    () async {
      final source = img.Image(width: 64, height: 64, numChannels: 4);
      img.fill(source, color: img.ColorRgba8(0, 120, 220, 255));
      final codec = await editorCodec(
        Uint8List.fromList(img.encodePng(source)),
      );
      final frame = (await codec.getNextFrame()).image;
      for (final brush in [null, .06]) {
        final recorder = ui.PictureRecorder();
        ViewportPainter(
          frame,
          EditDocument(),
          false,
          Offset.zero,
          1,
          -1,
          false,
          const [],
          const Offset(.5, .5),
          const Offset(200, 200),
          brush,
        ).paint(ui.Canvas(recorder), const ui.Size(300, 300));
        final picture = recorder.endRecording();
        final rendered = await picture.toImage(300, 300);
        final bytes = await rendered.toByteData(format: ui.ImageByteFormat.png);
        final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
        // Loupe center in the top-left corner displays the zoomed blue subject.
        expect(pixels.getPixel(62, 62).b, greaterThan(150));
        rendered.dispose();
        picture.dispose();
      }
      frame.dispose();
      codec.dispose();
    },
  );

  test(
    'text layers preserve font styles, alignment and label background',
    () async {
      final source = img.Image(width: 64, height: 64, numChannels: 4);
      final codec = await editorCodec(
        Uint8List.fromList(img.encodePng(source)),
      );
      final frame = (await codec.getNextFrame()).image;
      final layer = TextLayer(
        'HI',
        const Offset(.5, .5),
        .25,
        color: const ui.Color(0xffffffff),
        strokeWidth: 0,
        backgroundColor: const ui.Color(0xff00aa00),
        fontStyle: TextFontStyle.serif,
        align: ui.TextAlign.left,
      );
      final copied = layer.copy();
      expect(copied.fontStyle, TextFontStyle.serif);
      expect(copied.align, ui.TextAlign.left);
      expect(copied.backgroundColor, const ui.Color(0xff00aa00));

      final doc = EditDocument()..texts.add(layer);
      final output = await renderEditorFrame(frame, doc, pixels: 64);
      final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
      final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
      var greenPixels = 0;
      for (final p in pixels) {
        if (p.a > 200 && p.g > 140 && p.r < 40 && p.b < 40) greenPixels++;
      }
      expect(greenPixels, greaterThan(20));
      output.dispose();
      frame.dispose();
      codec.dispose();
    },
  );

  test('drawing strokes and decorations render onto the sticker', () async {
    final source = img.Image(width: 64, height: 64, numChannels: 4);
    final codec = await editorCodec(Uint8List.fromList(img.encodePng(source)));
    final frame = (await codec.getNextFrame()).image;
    final doc = EditDocument()
      ..drawings.add(
        DrawStroke(
          [const Offset(.15, .5), const Offset(.85, .5)],
          .12,
          const ui.Color(0xffff0000),
        ),
      )
      ..decorations.add(DecorationLayer('★', const Offset(.5, .25), .25));
    expect(doc.transformed, isTrue);
    final copy = doc.copy();
    doc.drawings.first.points.add(const Offset(.9, .9));
    doc.decorations.first.symbol = 'X';
    expect(copy.drawings.first.points.length, 2);
    expect(copy.decorations.first.symbol, '★');

    final output = await renderEditorFrame(frame, copy, pixels: 64);
    final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
    final pixels = img.decodePng(bytes!.buffer.asUint8List())!;
    expect(pixels.getPixel(32, 32).r, greaterThan(220));
    expect(pixels.getPixel(32, 32).a, greaterThan(220));
    output.dispose();
    frame.dispose();
    codec.dispose();
  });

  testWidgets('editor previews server cutout and can restore the original', (
    tester,
  ) async {
    final original = img.Image(width: 32, height: 32, numChannels: 4);
    img.fill(original, color: img.ColorRgba8(255, 255, 255, 255));
    final cutout = img.Image(width: 32, height: 32, numChannels: 4);
    img.fillRect(
      cutout,
      x1: 8,
      y1: 8,
      x2: 23,
      y2: 23,
      color: img.ColorRgba8(20, 200, 40, 255),
    );
    final originalBytes = Uint8List.fromList(img.encodePng(original));
    final cutoutBytes = Uint8List.fromList(img.encodePng(cutout));
    final calls = <String>[];
    EditedMedia? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await editMedia(
                context,
                originalBytes,
                'photo.png',
                previewCutout: (bytes, name, options) async {
                  calls.add(
                    '${options['backgroundRemovalMode']} ${options['personBorderWidth']}',
                  );
                  return cutoutBytes;
                },
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Background'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('People'));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    final border = find.byWidgetPredicate((w) => w is Slider && w.max == 32);
    expect(find.text('Off'), findsOneWidget);
    tester.widget<Slider>(border).onChanged!(8);
    await tester.pump();
    expect(find.text('8 px'), findsOneWidget);
    await tester.ensureVisible(find.text('Preview cutout now'));
    await tester.tap(find.text('Preview cutout now'));
    await tester.pump();
    for (
      var i = 0;
      i < 40 && find.text('Restore original').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(calls, ['person 8']);
    expect(find.text('Restore original'), findsOneWidget);

    await tester.tap(find.text('Use image'));
    await tester.pump();
    for (var i = 0; i < 40 && saved == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.options['backgroundRemovalMode'], 'none');
    expect(saved!.bytes, cutoutBytes);
  });

  testWidgets(
    'editor keeps only the people chosen until the photo is mirrored',
    (tester) async {
      final photo = img.Image(width: 64, height: 32, numChannels: 4);
      img.fill(photo, color: img.ColorRgba8(255, 255, 255, 255));
      final bytes = Uint8List.fromList(img.encodePng(photo));
      EditedMedia? saved;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await editMedia(
                  context,
                  bytes,
                  'photo.png',
                  findPeople: (bytes, name) async => const [
                    Rect.fromLTRB(0, 0, .4, 1),
                    Rect.fromLTRB(.6, 0, 1, 1),
                  ],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      Future<void> settle(bool Function() done) async {
        for (var i = 0; i < 40 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settle(
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      await tester.tap(find.byTooltip('Background'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('People'));
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Choose people'));
      await tester.tap(find.text('Choose people'));
      await tester.pump();
      await settle(() => find.text('Keep everyone').evaluate().isNotEmpty);

      await tester.tap(find.byKey(const ValueKey('person-box:0')));
      await tester.pump();
      await tester.tap(find.text('Keep 1 of 2'));
      await tester.pumpAndSettle();
      expect(find.text('Keeping 1 of 2 people'), findsOneWidget);

      await tester.tap(find.text('Use image'));
      await tester.pump();
      await settle(() => saved != null);
      expect(saved!.options['people'], '1');
      expect(saved!.recipe!.forOtherPhotos().people, isEmpty);
      final mirrored = saved!.recipe!.copy();
      final framing = mirrored.document.framing;
      mirrored.document.flipX = true;
      expect(mirrored.document.framing, isNot(framing));
    },
  );

  test(
    'animated effects export all selected frames with preserved timing',
    () async {
      final animation = img.Image(width: 12, height: 12, numChannels: 4);
      img.fill(animation, color: img.ColorRgba8(255, 0, 0, 255));
      animation.frameDuration = 100;
      final second = animation.addFrame();
      img.fill(second, color: img.ColorRgba8(0, 255, 0, 255));
      second.frameDuration = 300;
      final third = animation.addFrame();
      img.fill(third, color: img.ColorRgba8(0, 0, 255, 255));
      third.frameDuration = 200;
      final output = await renderEditedMedia(
        Uint8List.fromList(img.encodeGif(animation)),
        'source.gif',
        EditorRecipe(
          document: EditDocument()..rotation = 1,
          trimStart: .1,
          trimEnd: .6,
          fps: 20,
        ),
        animated: true,
      );
      final result = img.decodeGif(output.bytes)!;
      expect(result.width, 512);
      expect(result.numFrames, 2);
      expect(result.frames.map((f) => f.frameDuration), [300, 200]);
      expect(result.frames.first.getPixel(256, 256).g, greaterThan(200));
      expect(result.frames.last.getPixel(256, 256).b, greaterThan(200));
      expect(output.options['animatedTrimStart'], 0);
      expect(output.options['animatedTrimEnd'], .5);
    },
  );

  test('an animation too big to upload is exported smaller', () async {
    var seed = 1;
    img.Image noise() {
      final frame = img.Image(width: 64, height: 64, numChannels: 4);
      for (final pixel in frame) {
        seed = (seed * 75 + 74) % 65537;
        pixel.setRgba(seed % 256, seed ~/ 256 % 256, 128, 255);
      }
      return frame..frameDuration = 100;
    }

    final animation = noise()..addFrame(noise());
    const limit = 150 * 1024;
    final output = await renderEditedMedia(
      Uint8List.fromList(img.encodeGif(animation)),
      'clip.gif',
      EditorRecipe(document: EditDocument()..rotation = 1),
      animated: true,
      maxBytes: limit,
    );
    final result = img.decodeGif(output.bytes)!;
    expect(output.bytes.length, lessThanOrEqualTo(limit));
    expect(result.width, lessThan(512));
    expect(result.numFrames, greaterThan(1));
    expect(output.options['animatedTrimEnd'], .2);
  });

  testWidgets('text follows the fingers without jumping or a dead zone', (
    tester,
  ) async {
    final bytes = Uint8List.fromList(
      img.encodePng(img.Image(width: 32, height: 32, numChannels: 4)),
    );
    final document = EditDocument()
      ..texts.add(TextLayer('Hi', const Offset(.5, .5), .125));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => editMedia(
              context,
              bytes,
              'photo.png',
              initial: EditorRecipe(document: document),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();

    final canvas = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is ViewportPainter,
    );
    TextLayer layer() =>
        (tester.widget<CustomPaint>(canvas).painter! as ViewportPainter)
            .doc
            .texts
            .single;
    final center = tester.getCenter(canvas);

    // Grab the text a little below its middle and drag sideways.
    final drag = await tester.startGesture(center + const Offset(0, 20));
    await drag.moveBy(const Offset(10, 0));
    await drag.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(layer().position.dx, greaterThan(.5));
    expect(layer().position.dy, closeTo(.5, .001));
    await drag.up();
    await tester.pump(const Duration(seconds: 1));

    // A slight turn around one finger, without pinching, rotates it.
    final left = await tester.startGesture(center - const Offset(60, 0));
    final right = await tester.startGesture(center + const Offset(60, 0));
    for (var i = 0; i < 4; i++) {
      await right.moveBy(const Offset(0, 2));
    }
    await tester.pump();
    expect(layer().rotation, isNot(0));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
  });

  for (final tool in const ['Move / zoom', 'Crop', 'Adjust']) {
    testWidgets('a pinch in the $tool tool resizes the image under it', (
      tester,
    ) async {
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 32, height: 32, numChannels: 4)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => editMedia(context, bytes, 'photo.png'),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (
        var i = 0;
        i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip(tool));
      await tester.tap(find.byTooltip(tool));
      await tester.pumpAndSettle();

      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is ViewportPainter,
      );
      EditDocument doc() =>
          (tester.widget<CustomPaint>(canvas).painter! as ViewportPainter).doc;
      final center = tester.getCenter(canvas);

      // Spread two fingers around a point right of the middle.
      final left = await tester.startGesture(center + const Offset(20, 0));
      final right = await tester.startGesture(center + const Offset(100, 0));
      // Small first steps start the gesture before the real spread.
      await left.moveBy(const Offset(-30, 0));
      await right.moveBy(const Offset(30, 0));
      await left.moveBy(const Offset(-40, 0));
      await right.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(doc().imageScale, greaterThan(1));
      expect(doc().imageOffset.dx, lessThan(0));
      expect(doc().imageOffset.dy, closeTo(0, .001));
      final scale = doc().imageScale, offset = doc().imageOffset;

      // Putting a finger back to pinch again keeps what is already there.
      await left.up();
      final again = await tester.startGesture(center - const Offset(40, 0));
      await tester.pump();
      expect(doc().imageScale, scale);
      await again.up();

      // The finger that stays down afterwards moves nothing.
      await right.moveBy(const Offset(-60, 40));
      await right.moveBy(const Offset(-20, 20));
      await tester.pump();
      expect(doc().imageScale, scale);
      expect(doc().imageOffset, offset);
      expect(doc().crop, const Rect.fromLTWH(0, 0, 1, 1));
      await right.up();
      await tester.pumpAndSettle();
    });
  }

  for (final (length, fps) in const [(2000, 30), (4000, 15)]) {
    testWidgets('a $length ms clip starts at $fps FPS', (tester) async {
      final animation = img.Image(width: 12, height: 12, numChannels: 4)
        ..frameDuration = length ~/ 2;
      animation.addFrame().frameDuration = length ~/ 2;
      final bytes = Uint8List.fromList(img.encodeGif(animation));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  editMedia(context, bytes, 'clip.gif', animated: true),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (
        var i = 0;
        i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Animation'));
      await tester.tap(find.byTooltip('Animation'));
      await tester.pumpAndSettle();
      final slider = tester.widget<Slider>(
        find.descendant(
          of: find.widgetWithText(Row, 'FPS'),
          matching: find.byType(Slider),
        ),
      );
      expect(slider.value, fps);
    });
  }

  testWidgets('a reopened animation keeps its own frame rate', (tester) async {
    final animation = img.Image(width: 8, height: 8, numChannels: 4)
      ..frameDuration = 50;
    for (var i = 0; i < 39; i++) {
      animation.addFrame().frameDuration = 50;
    }
    final bytes = Uint8List.fromList(img.encodeGif(animation));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => editMedia(
              context,
              bytes,
              'sticker.gif',
              animated: true,
              initial: EditorRecipe(document: EditDocument()),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Animation'));
    await tester.tap(find.byTooltip('Animation'));
    await tester.pumpAndSettle();

    expect(find.text('20.0'), findsOneWidget);
  });

  testWidgets('trim accepts exact seconds typed in the fields', (tester) async {
    final animation = img.Image(width: 8, height: 8, numChannels: 4)
      ..frameDuration = 1000;
    for (var i = 0; i < 3; i++) {
      animation.addFrame().frameDuration = 1000;
    }
    final bytes = Uint8List.fromList(img.encodeGif(animation));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                editMedia(context, bytes, 'clip.gif', animated: true),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Animation'));
    await tester.tap(find.byTooltip('Animation'));
    await tester.pumpAndSettle();

    final start = find.widgetWithText(TextField, 'Start (seconds)');
    final end = find.widgetWithText(TextField, 'End (seconds)');
    String shown(Finder field) =>
        tester.widget<TextField>(field).controller!.text;
    Future<void> enter(Finder field, String value) async {
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await enter(end, '2,5');
    expect(shown(end), '2.50');
    expect(find.text('Length 2.50 seconds'), findsOneWidget);

    await enter(start, '3');
    expect(shown(start), '3.00');
    expect(shown(end), '3.10');

    await enter(end, '99');
    expect(shown(end), '4.00');

    await enter(start, 'abc');
    expect(shown(start), '3.00');
  });
}
