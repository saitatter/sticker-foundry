import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Shows the people found in a photo and returns the indexes of those to keep.
/// An empty list means everyone; `null` means the choice was cancelled.
class PeoplePicker extends StatefulWidget {
  final Uint8List photo;
  final double aspectRatio;

  /// One box per person, as fractions of the photo.
  final List<Rect> people;
  final List<int> chosen;
  const PeoplePicker({
    super.key,
    required this.photo,
    required this.aspectRatio,
    required this.people,
    this.chosen = const [],
  });
  @override
  State<PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<PeoplePicker> {
  late final chosen = <int>{
    if (widget.chosen.isEmpty)
      for (var i = 0; i < widget.people.length; i++) i
    else
      ...widget.chosen,
  };

  void toggle(int index) => setState(() {
    if (!chosen.remove(index)) chosen.add(index);
  });

  void done() => Navigator.pop(
    context,
    chosen.length == widget.people.length ? <int>[] : (chosen.toList()..sort()),
  );

  Widget box(int index, Size size) {
    final rect = widget.people[index];
    final selected = chosen.contains(index);
    final color = selected
        ? Theme.of(context).colorScheme.primary
        : Colors.grey;
    return Positioned.fromRect(
      rect: Rect.fromLTRB(
        rect.left * size.width,
        rect.top * size.height,
        rect.right * size.width,
        rect.bottom * size.height,
      ),
      child: GestureDetector(
        key: ValueKey('person-box:$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () => toggle(index),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: color, width: selected ? 3 : 1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: CircleAvatar(
              radius: 12,
              backgroundColor: color,
              foregroundColor: Colors.white,
              child: Text('${index + 1}', style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Smaller boxes go on top, so a person in front of another can be tapped.
    double area(int i) => widget.people[i].width * widget.people[i].height;
    final order = [for (var i = 0; i < widget.people.length; i++) i]
      ..sort((a, b) => area(b).compareTo(area(a)));
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Choose people'),
          leading: const CloseButton(),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: widget.aspectRatio,
                    child: LayoutBuilder(
                      builder: (context, constraints) => Stack(
                        children: [
                          Positioned.fill(
                            child: Image.memory(widget.photo, fit: BoxFit.fill),
                          ),
                          for (final i in order) box(i, constraints.biggest),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var i = 0; i < widget.people.length; i++)
                      FilterChip(
                        label: Text('Person ${i + 1}'),
                        selected: chosen.contains(i),
                        onSelected: (_) => toggle(i),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: FilledButton(
                  onPressed: chosen.isEmpty ? null : done,
                  child: Text(
                    chosen.length == widget.people.length
                        ? 'Keep everyone'
                        : 'Keep ${chosen.length} of ${widget.people.length}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
