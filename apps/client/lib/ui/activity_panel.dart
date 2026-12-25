import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/store.dart';
import 'common.dart';
import 'activity_entry.dart';

class ActivityPanel extends StatefulWidget {
  final FoundryStore store;
  final String packId;
  final bool manage;
  const ActivityPanel({
    super.key,
    required this.store,
    required this.packId,
    required this.manage,
  });
  @override
  State<ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<ActivityPanel> {
  late Future<dynamic> data;
  int page = 0, size = 10;
  String get path => 'packs/${widget.packId}/activity';
  // One entry beyond the page tells whether another page follows.
  Future<dynamic> fetch() =>
      widget.store.api.request('$path?limit=${size + 1}&offset=${page * size}');
  @override
  void initState() {
    super.initState();
    data = fetch();
  }

  void reload() => setState(() {
    data = fetch();
  });
  void show(int next) => setState(() {
    page = next;
    data = fetch();
  });
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (_, snapshot) {
      if (snapshot.hasError) {
        return requestFailure(snapshot.error, reload);
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final rows = objects(snapshot.data);
      final more = rows.length > size;
      return Column(
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<int>(
                value: size,
                items: [10, 25, 50]
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text('$v per page'),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  size = v!;
                  show(0);
                },
              ),
              action(
                Icons.chevron_left,
                'Previous page',
                page > 0 ? () => show(page - 1) : null,
              ),
              Text('Page ${page + 1}'),
              action(
                Icons.chevron_right,
                'Next page',
                more ? () => show(page + 1) : null,
              ),
              action(Icons.refresh, 'Refresh activity', reload),
              if (widget.manage)
                TextButton(
                  onPressed: () async {
                    if (await confirm(context, 'Clear activity history?')) {
                      await widget.store.run(() async {
                        await widget.store.api.request(path, method: 'DELETE');
                        reload();
                      });
                    }
                  },
                  child: const Text('Clear history'),
                ),
            ],
          ),
          Expanded(
            child: ListView(
              children: [
                if (rows.isEmpty)
                  const ListTile(title: Text('No activity yet')),
                for (final row in rows.take(size))
                  ActivityEntry(
                    entry: row,
                    onDelete: widget.manage
                        ? () => widget.store.run(() async {
                            await widget.store.api.request(
                              '$path/${row['id']}',
                              method: 'DELETE',
                            );
                            reload();
                          })
                        : null,
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
