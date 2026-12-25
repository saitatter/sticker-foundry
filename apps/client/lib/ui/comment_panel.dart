import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/store.dart';
import 'common.dart';

class CommentPanel extends StatelessWidget {
  final FoundryStore store;
  final String path;
  final bool manage;
  const CommentPanel({
    super.key,
    required this.store,
    required this.path,
    this.manage = false,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Comments'),
      automaticallyImplyLeading: false,
    ),
    body: RemoteList(
      store: store,
      path: path,
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.add_comment_outlined),
          label: const Text('Add comment'),
          onPressed: () async {
            final d = await formDialog(context, 'Comment', {'body': 'Comment'});
            if (d != null) {
              await store.run(
                () => store.api.request(path, method: 'POST', data: d),
              );
            }
          },
        ),
      ],
      item: (row, reload) => ListTile(
        title: Text('${object(row['user'])['displayName']}'),
        subtitle: Text('${row['body']}'),
        trailing: manage || row['userId'] == store.user?['id']
            ? action(
                Icons.delete_outline,
                'Delete comment',
                () => store.run(() async {
                  await store.api.request(
                    '$path/${row['id']}',
                    method: 'DELETE',
                  );
                  reload();
                }),
              )
            : null,
      ),
    ),
  );
}
