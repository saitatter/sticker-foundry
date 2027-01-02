part of 'image_editor.dart';

extension _EditorPanel on _ImageEditorState {
  // The edited end of the trim wins; the other one moves to keep 0.1-10 seconds.
  void trimTo({double? start, double? end}) {
    var from = trim.start, to = trim.end;
    if (start != null) {
      from = start.clamp(0.0, math.max(0.0, duration - .1));
      to = math.max(from + .1, math.min(to, from + 10));
    } else {
      to = end!.clamp(math.min(.1, duration), duration);
      from = math.max(0.0, math.min(to - .1, math.max(from, to - 10)));
    }
    rebuild(() => trim = RangeValues(from, math.min(to, duration)));
    seek(from);
  }

  Widget slider(
    String title,
    double value,
    double min,
    double max,
    ValueChanged<double> action,
  ) => Row(
    children: [
      SizedBox(width: 80, child: Text(title)),
      Expanded(
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChangeStart: (_) => checkpoint(),
          onChanged: (v) {
            rebuild(() => action(v));
            updatePreview();
          },
        ),
      ),
      SizedBox(width: 36, child: Text(value.toStringAsFixed(1))),
    ],
  );
  Widget panel() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label(tool), style: Theme.of(context).textTheme.titleSmall),
      if (tool == EditorTool.move) ...[
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PopupMenuButton<String>(
              tooltip: 'Image presets',
              onSelected: (name) => change(() {
                doc.preset(name);
                if (doc.texts.isNotEmpty) selectedText = doc.texts.length - 1;
              }),
              itemBuilder: (_) => ['Meme cutout', 'Soft shadow', 'Bold outline']
                  .map((name) => PopupMenuItem(value: name, child: Text(name)))
                  .toList(),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome_outlined),
                    SizedBox(width: 6),
                    Text('Presets'),
                  ],
                ),
              ),
            ),
            TextButton(
              onPressed: () => change(() {
                doc = EditDocument();
                selectedText = -1;
                selectedDecoration = -1;
                background = 'none';
                personBorderWidth = 0;
                people = [];
                chosenFps = null;
                quality = 82;
                optimize = false;
                compressAnimation = true;
                trim = RangeValues(0, math.min(10, duration));
                seek(0);
              }),
              child: const Text('Reset all'),
            ),
          ],
        ),
        const Text('Pinch to resize the image, drag to move it.'),
        slider('Image zoom', doc.imageScale, .25, 3, (v) => doc.imageScale = v),
      ],
      if (widget.allowBatch)
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Apply these edits to all selected images'),
          value: applyAll,
          onChanged: (v) => rebuild(() => applyAll = v!),
        ),
      if (tool == EditorTool.crop) ...[
        const Text(
          'Drag a corner to crop, drag inside the frame to move it, or '
          'pinch to resize the image.',
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              tooltip: 'Rotate left',
              onPressed: () =>
                  change(() => doc.rotation = (doc.rotation - 1) % 4),
              icon: const Icon(Icons.rotate_left),
            ),
            IconButton(
              tooltip: 'Rotate right',
              onPressed: () =>
                  change(() => doc.rotation = (doc.rotation + 1) % 4),
              icon: const Icon(Icons.rotate_right),
            ),
            IconButton(
              tooltip: 'Flip horizontal',
              isSelected: doc.flipX,
              onPressed: () => change(() => doc.flipX = !doc.flipX),
              icon: const Icon(Icons.flip),
            ),
            IconButton(
              tooltip: 'Flip vertical',
              isSelected: doc.flipY,
              onPressed: () => change(() => doc.flipY = !doc.flipY),
              icon: Transform.rotate(
                angle: math.pi / 2,
                child: const Icon(Icons.flip),
              ),
            ),
            TextButton(
              onPressed: () =>
                  change(() => doc.crop = const Rect.fromLTWH(.1, .1, .8, .8)),
              child: const Text('Square'),
            ),
            TextButton(
              onPressed: () => change(() {
                doc.crop = const Rect.fromLTWH(0, 0, 1, 1);
                doc.cropShape = CropShape.rectangle;
              }),
              child: const Text('Reset crop'),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final entry in const [
              (CropShape.rectangle, 'Rectangle'),
              (CropShape.circle, 'Circle'),
              (CropShape.rounded, 'Rounded'),
              (CropShape.heart, 'Heart'),
              (CropShape.star, 'Star'),
            ])
              ChoiceChip(
                label: Text(entry.$2),
                selected: doc.cropShape == entry.$1,
                onSelected: (_) => change(() => doc.cropShape = entry.$1),
              ),
          ],
        ),
      ],
      if (tool == EditorTool.crop) ...[
        slider('Image zoom', doc.imageScale, .25, 3, (v) => doc.imageScale = v),
        slider(
          'Offset X',
          doc.imageOffset.dx * 100,
          -100,
          100,
          (v) => doc.imageOffset = Offset(v / 100, doc.imageOffset.dy),
        ),
        slider(
          'Offset Y',
          doc.imageOffset.dy * 100,
          -100,
          100,
          (v) => doc.imageOffset = Offset(doc.imageOffset.dx, v / 100),
        ),
      ],
      if (tool == EditorTool.text) ...[
        const Text(
          'Drag text to move; pinch with two fingers to resize or rotate.',
        ),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: text,
              icon: const Icon(Icons.add),
              label: const Text('Add text'),
            ),
            if (selectedText >= 0 && selectedText < doc.texts.length) ...[
              IconButton(
                tooltip: 'Edit selected text',
                onPressed: () => text(index: selectedText),
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                tooltip: 'Delete selected text',
                onPressed: () => change(() {
                  doc.texts.removeAt(selectedText);
                  selectedText = -1;
                }),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        if (selectedText >= 0 && selectedText < doc.texts.length)
          slider(
            'Size',
            doc.texts[selectedText].size * 512,
            18,
            140,
            (v) => doc.texts[selectedText].size = v / 512,
          ),
      ],
      if (tool == EditorTool.text &&
          selectedText >= 0 &&
          selectedText < doc.texts.length) ...[
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final entry in const [
              (TextFontStyle.bold, 'Bold'),
              (TextFontStyle.classic, 'Classic'),
              (TextFontStyle.serif, 'Serif'),
              (TextFontStyle.mono, 'Mono'),
              (TextFontStyle.italic, 'Italic'),
            ])
              ChoiceChip(
                label: Text(entry.$2),
                selected: doc.texts[selectedText].fontStyle == entry.$1,
                onSelected: (_) =>
                    change(() => doc.texts[selectedText].fontStyle = entry.$1),
              ),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () => color(false),
              icon: Icon(Icons.circle, color: doc.texts[selectedText].color),
              label: const Text('Fill'),
            ),
            TextButton.icon(
              onPressed: () => color(true),
              icon: Icon(
                Icons.circle_outlined,
                color: doc.texts[selectedText].strokeColor,
              ),
              label: const Text('Outline'),
            ),
            TextButton.icon(
              onPressed: pickTextBackground,
              icon: Icon(
                Icons.rounded_corner,
                color: doc.texts[selectedText].backgroundColor,
              ),
              label: const Text('Label'),
            ),
            if (doc.texts[selectedText].backgroundColor != null)
              IconButton(
                tooltip: 'Remove text background',
                onPressed: () => change(
                  () => doc.texts[selectedText].backgroundColor = null,
                ),
                icon: const Icon(Icons.close, size: 18),
              ),
            for (final entry in const [
              (TextAlign.left, Icons.format_align_left, 'Align left'),
              (TextAlign.center, Icons.format_align_center, 'Align center'),
              (TextAlign.right, Icons.format_align_right, 'Align right'),
            ])
              IconButton(
                tooltip: entry.$3,
                isSelected: doc.texts[selectedText].align == entry.$1,
                onPressed: () =>
                    change(() => doc.texts[selectedText].align = entry.$1),
                icon: Icon(entry.$2, size: 20),
              ),
          ],
        ),
        slider(
          'Text angle',
          doc.texts[selectedText].rotation,
          -180,
          180,
          (v) => doc.texts[selectedText].rotation = v,
        ),
        slider(
          'Stroke',
          doc.texts[selectedText].strokeWidth,
          0,
          12,
          (v) => doc.texts[selectedText].strokeWidth = v,
        ),
      ],
      if (tool == EditorTool.effects) ...[
        CheckboxListTile(
          dense: true,
          title: const Text('Auto-fit subject'),
          value: doc.autoFit,
          onChanged: (v) => change(() => doc.autoFit = v!),
        ),
        if (doc.autoFit)
          slider(
            'Padding',
            doc.padding * 100,
            0,
            30,
            (v) => doc.padding = v / 100,
          ),
        CheckboxListTile(
          dense: true,
          title: const Text('Sticker outline'),
          value: doc.outline,
          onChanged: (v) => change(() => doc.outline = v!),
        ),
        if (doc.outline) ...[
          TextButton.icon(
            onPressed: pickOutlineColor,
            icon: Icon(Icons.circle, color: doc.outlineColor),
            label: const Text('Outline color'),
          ),
          slider(
            'Outline',
            doc.outlineWidth,
            1,
            16,
            (v) => doc.outlineWidth = v,
          ),
        ],
        CheckboxListTile(
          dense: true,
          title: const Text('Soft shadow'),
          value: doc.shadow,
          onChanged: (v) => change(() => doc.shadow = v!),
        ),
      ],
      if (tool == EditorTool.freehand) ...[
        const Text(
          'Draw around what you want to keep, then lift your finger: everything outside the line is cut away. Draw again to add more areas.',
        ),
        TextButton.icon(
          onPressed: doc.lasso.isEmpty ? null : () => change(doc.lasso.clear),
          icon: const Icon(Icons.layers_clear),
          label: const Text('Clear freehand cut'),
        ),
        const Text(
          'Use Restore to bring parts back, or Erase to refine the edge.',
        ),
      ],
      if (tool == EditorTool.draw) ...[
        const Text('Draw directly on the sticker. Use two fingers to zoom.'),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final c in const [
              Colors.red,
              Colors.amber,
              Colors.green,
              Colors.blue,
              Colors.white,
              Colors.black,
            ])
              IconButton(
                tooltip:
                    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
                isSelected: drawColor == c,
                onPressed: () => rebuild(() => drawColor = c),
                icon: Icon(
                  drawColor == c ? Icons.check_circle : Icons.circle,
                  color: c,
                ),
              ),
            TextButton.icon(
              onPressed: pickDrawColor,
              icon: Icon(Icons.palette_outlined, color: drawColor),
              label: const Text('Color'),
            ),
            TextButton.icon(
              onPressed: doc.drawings.isEmpty
                  ? null
                  : () => change(doc.drawings.clear),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear'),
            ),
          ],
        ),
        slider('Brush', drawWidth * 512, 2, 48, (v) => drawWidth = v / 512),
      ],
      if (tool == EditorTool.decorate) ...[
        const Text(
          'Tap a decoration to add it. Drag to move; pinch to resize or rotate.',
        ),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final symbol in const [
              '🕶️',
              '👑',
              '❤️',
              '🔥',
              '😂',
              '✨',
              '🎉',
              '💥',
              '💯',
              '⭐',
              '🧢',
              '🎀',
              '👀',
              '💀',
              '🫶',
              '💬',
            ])
              ActionChip(
                label: Text(symbol, style: const TextStyle(fontSize: 18)),
                onPressed: () => addDecoration(symbol),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('Custom'),
              onPressed: customDecoration,
            ),
          ],
        ),
        if (selectedDecoration >= 0 &&
            selectedDecoration < doc.decorations.length) ...[
          Row(
            children: [
              Text('Selected: ${doc.decorations[selectedDecoration].symbol}'),
              const Spacer(),
              IconButton(
                tooltip: 'Delete selected decoration',
                onPressed: () => change(() {
                  doc.decorations.removeAt(selectedDecoration);
                  selectedDecoration = -1;
                }),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          slider(
            'Size',
            doc.decorations[selectedDecoration].size * 512,
            32,
            240,
            (v) => doc.decorations[selectedDecoration].size = v / 512,
          ),
          slider(
            'Angle',
            doc.decorations[selectedDecoration].rotation,
            -180,
            180,
            (v) => doc.decorations[selectedDecoration].rotation = v,
          ),
        ],
      ],
      if ([EditorTool.erase, EditorTool.restore].contains(tool)) ...[
        const Text('Paint directly on the image. Use two fingers to zoom.'),
        slider('Brush', brush * 512, 4, 96, (v) => brush = v / 512),
      ],
      if (tool == EditorTool.adjust) ...[
        slider(
          'Brightness',
          doc.brightness,
          -.5,
          .5,
          (v) => doc.brightness = v,
        ),
        slider('Contrast', doc.contrast, .2, 2, (v) => doc.contrast = v),
        slider('Saturation', doc.saturation, 0, 2, (v) => doc.saturation = v),
        slider('Warmth', doc.warmth, -1, 1, (v) => doc.warmth = v),
        slider('Tint', doc.tint, -1, 1, (v) => doc.tint = v),
        slider('Sharpen', doc.sharpen, 0, 1, (v) => doc.sharpen = v),
        CheckboxListTile(
          dense: true,
          title: const Text('Grayscale'),
          value: doc.grayscale,
          onChanged: (v) => change(() => doc.grayscale = v!),
        ),
        TextButton(
          onPressed: () => change(() {
            doc.brightness = 0;
            doc.contrast = 1;
            doc.saturation = 1;
            doc.grayscale = false;
            doc.warmth = 0;
            doc.tint = 0;
            doc.sharpen = 0;
          }),
          child: const Text('Reset color'),
        ),
      ],
      if (tool == EditorTool.background) ...[
        CheckboxListTile(
          dense: true,
          title: const Text('Remove light background locally'),
          value: doc.removeLightBackground,
          onChanged: (v) => change(() => doc.removeLightBackground = v!),
        ),
        if (widget.animated)
          const Text(
            'Local cleanup applies to every frame; server AI cleanup is for static stickers.',
          ),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'none', label: Text('None')),
            ButtonSegment(value: 'threshold', label: Text('Clean')),
            ButtonSegment(value: 'ai', label: Text('AI')),
            ButtonSegment(value: 'person', label: Text('People')),
          ],
          selected: {background},
          onSelectionChanged: widget.animated
              ? null
              : (v) => rebuild(() => background = v.first),
        ),
        Text(
          cutoutApplied
              ? 'Preview applied. Refine edges with Erase or Restore, or restore the original photo.'
              : background == 'person'
              ? 'Your server cuts out the person with an AI model. Set the white border, then preview to refine edges before saving.'
              : 'Background removal runs on your server. Preview now to refine edges, or let it run when you save.',
        ),
        if (background == 'person' && !widget.tray)
          Row(
            children: [
              const SizedBox(width: 80, child: Text('Border')),
              Expanded(
                child: Slider(
                  value: personBorderWidth.toDouble(),
                  max: 32,
                  divisions: 32,
                  semanticFormatterCallback: (v) => '${v.round()} pixels',
                  onChanged: (v) =>
                      rebuild(() => personBorderWidth = v.round()),
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  personBorderWidth == 0 ? 'Off' : '$personBorderWidth px',
                ),
              ),
            ],
          ),
        if (background == 'person' && !widget.tray && widget.findPeople != null)
          OutlinedButton.icon(
            onPressed: findingPeople || cutoutRunning || exporting
                ? null
                : choosePeople,
            icon: findingPeople
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.groups_outlined),
            label: Text(
              findingPeople
                  ? 'Looking for people...'
                  : chosenPeople.isEmpty
                  ? 'Choose people'
                  : 'Keeping ${chosenPeople.length} of $peopleFound people',
            ),
          ),
        if (widget.previewCutout != null && !widget.animated && !widget.tray)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: background == 'none' || cutoutRunning || exporting
                    ? null
                    : runCutoutPreview,
                icon: cutoutRunning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_fix_high),
                label: Text(
                  cutoutRunning ? 'Cutting out...' : 'Preview cutout now',
                ),
              ),
              if (cutoutApplied)
                OutlinedButton.icon(
                  onPressed: cutoutRunning || exporting ? null : revertCutout,
                  icon: const Icon(Icons.restore),
                  label: const Text('Restore original'),
                ),
            ],
          ),
        if (background != 'none' || doc.removeLightBackground) ...[
          slider('Threshold', threshold, 180, 255, (v) => threshold = v),
          slider('Feather', feather, 0, 48, (v) => feather = v),
          CheckboxListTile(
            dense: true,
            title: const Text('Clean speckles'),
            value: cleanup,
            onChanged: (v) => change(() => cleanup = v!),
          ),
          slider('Speckles', speckle, 4, 180, (v) => speckle = v),
        ],
      ],
      if (tool == EditorTool.animation) ...[
        Row(
          children: [
            IconButton(
              tooltip: playing ? 'Pause animation' : 'Play animation',
              onPressed: frames.length > 1 ? play : null,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
            ),
            Expanded(
              child: Slider(
                semanticFormatterCallback: (v) =>
                    '${v.toStringAsFixed(2)} seconds',
                value: timeline.value * duration,
                min: 0,
                max: duration,
                onChanged: seek,
              ),
            ),
            Text('${(timeline.value * duration).toStringAsFixed(2)}s'),
          ],
        ),
        Text(
          '${frames.length} frames · ${duration.toStringAsFixed(2)} seconds',
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: SecondsField(
                label: 'Start (seconds)',
                value: trim.start,
                canApply: (v) =>
                    v >= 0 && trim.end - v >= .1 && trim.end - v <= 10,
                onChanged: (v) => trimTo(start: v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SecondsField(
                label: 'End (seconds)',
                value: trim.end,
                canApply: (v) =>
                    v <= duration &&
                    v - trim.start >= .1 &&
                    v - trim.start <= 10,
                onChanged: (v) => trimTo(end: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text('Length ${(trim.end - trim.start).toStringAsFixed(2)} seconds'),
        RangeSlider(
          values: trim,
          min: 0,
          max: math.max(duration, .1),
          onChanged: (v) {
            if (v.end - v.start >= .1 && v.end - v.start <= 10) {
              rebuild(() => trim = v);
              seek(v.start);
            }
          },
        ),
        slider('FPS', fps, 1, 30, (v) => chosenFps = v),
        CheckboxListTile(
          dense: true,
          title: const Text('Compress animation'),
          value: compressAnimation,
          onChanged: (v) => rebuild(() => compressAnimation = v!),
        ),
        if (compressAnimation)
          slider('Quality', quality, 35, 95, (v) => quality = v),
      ],
      if (!widget.tray && !widget.animated && tool == EditorTool.effects) ...[
        CheckboxListTile(
          dense: true,
          title: const Text('Optimize output size'),
          value: optimize,
          onChanged: (v) => rebuild(() => optimize = v!),
        ),
        if (optimize) slider('Quality', quality, 35, 95, (v) => quality = v),
      ],
      if (tool == EditorTool.details) ...[
        TextField(
          controller: emoji,
          decoration: const InputDecoration(
            labelText: 'Emojis, separated by commas',
          ),
        ),
        TextField(
          controller: alt,
          maxLength: 125,
          decoration: const InputDecoration(
            labelText: 'Accessibility description',
          ),
        ),
      ],
    ],
  );
}

class SecondsField extends StatefulWidget {
  final String label;
  final double value;
  final bool Function(double) canApply;
  final ValueChanged<double> onChanged;
  const SecondsField({
    super.key,
    required this.label,
    required this.value,
    required this.canApply,
    required this.onChanged,
  });
  @override
  State<SecondsField> createState() => _SecondsFieldState();
}

class _SecondsFieldState extends State<SecondsField> {
  late final controller = TextEditingController(text: text);
  final focus = FocusNode();
  String get text => widget.value.toStringAsFixed(2);
  double? get typed =>
      double.tryParse(controller.text.trim().replaceAll(',', '.'));

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (!focus.hasFocus) finish();
    });
  }

  @override
  void didUpdateWidget(SecondsField old) {
    super.didUpdateWidget(old);
    // Leave what is being typed alone.
    if (!focus.hasFocus) controller.text = text;
  }

  void finish() {
    final value = typed;
    if (value != null && value != double.parse(text)) widget.onChanged(value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) controller.text = text;
    });
  }

  @override
  void dispose() {
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textInputAction: TextInputAction.done,
    decoration: InputDecoration(labelText: widget.label),
    onChanged: (_) {
      final value = typed;
      if (value != null && widget.canApply(value)) widget.onChanged(value);
    },
    onSubmitted: (_) => focus.unfocus(),
    onTapOutside: (_) => focus.unfocus(),
  );
}
