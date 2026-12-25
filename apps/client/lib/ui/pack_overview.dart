part of 'pack.dart';

extension _PackSections on _PackScreenState {
  Widget people() => !manage
      ? const Center(child: Text('The pack owner manages members and invites.'))
      : DefaultTabController(
          length: 2,
          child: Column(
            children: [
              const TabBar(
                tabs: [
                  Tab(text: 'Members'),
                  Tab(text: 'Invites'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    RemoteList(
                      store: s,
                      path: '$base/members',
                      item: (row, reload) => ListTile(
                        title: Text('${object(row['user'])['displayName']}'),
                        subtitle: Text(
                          '${object(row['user'])['email']} · ${row['role']}',
                        ),
                        trailing: manage && row['role'] != 'OWNER'
                            ? PopupMenuButton<String>(
                                onSelected: (v) async {
                                  await mutate(
                                    '$base/members/${row['id']}',
                                    method: v == 'REMOVE' ? 'DELETE' : 'PATCH',
                                    data: v == 'REMOVE' ? null : {'role': v},
                                  );
                                  reload();
                                },
                                itemBuilder: (_) =>
                                    ['EDITOR', 'VIEWER', 'REMOVE']
                                        .map(
                                          (v) => PopupMenuItem(
                                            value: v,
                                            child: Text(v),
                                          ),
                                        )
                                        .toList(),
                              )
                            : null,
                      ),
                    ),
                    RemoteList(
                      store: s,
                      path: '$base/invites',
                      actions: [
                        if (manage)
                          TextButton.icon(
                            icon: const Icon(Icons.person_add_alt),
                            label: const Text('Invite'),
                            onPressed: () async {
                              final d = await formDialog(
                                context,
                                'Create invite',
                                {
                                  'email': 'Email (optional)',
                                  'expiresAt': 'Expiry ISO date (optional)',
                                },
                                optional: {'email', 'expiresAt'},
                                choices: {
                                  'role': ['EDITOR', 'VIEWER'],
                                },
                              );
                              if (d != null) {
                                d.removeWhere((k, v) => v == '');
                                await mutate('$base/invites', data: d);
                                if (mounted) rebuild(() {});
                              }
                            },
                          ),
                      ],
                      item: (row, reload) => ListTile(
                        title: Row(
                          children: [
                            Expanded(child: SelectableText('${row['code']}')),
                            action(Icons.copy, 'Copy invite code', () async {
                              await Clipboard.setData(
                                ClipboardData(text: '${row['code']}'),
                              );
                              s.notice = 'Invite code copied';
                              s.changed();
                            }),
                          ],
                        ),
                        subtitle: Text(
                          '${row['email'] ?? 'Anyone with this code'} · ${row['role']} · ${row['acceptedAt'] != null ? 'Accepted' : row['expiresAt'] ?? 'No expiry'}',
                        ),
                        trailing: manage
                            ? action(Icons.close, 'Revoke', () async {
                                await mutate(
                                  '$base/invites/${row['id']}',
                                  method: 'DELETE',
                                );
                                reload();
                              })
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
  Widget overview() {
    final rows = objects(pack!['stickers']);
    if (member && !s.offline) {
      latestActivity ??= s.api.request('$base/activity?limit=1');
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: SizedBox(
            width: 64,
            height: 64,
            child: FutureBuilder<Uint8List?>(
              future: s.cover(pack!, public: widget.public),
              builder: (_, snap) => snap.hasData
                  ? Image.memory(snap.data!)
                  : const Icon(Icons.collections_outlined),
            ),
          ),
          title: Text('${pack!['name']}'),
          subtitle: Text(
            '${pack!['publisher']} · ${fieldLabel('${pack!['role'] ?? (manage
                    ? 'OWNER'
                    : edit
                    ? 'EDITOR'
                    : 'VIEWER')}')}',
          ),
        ),
        if ('${pack!['description'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text('${pack!['description']}'),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            Chip(label: Text('${rows.length}/30 stickers')),
            Chip(
              label: Text(
                '${rows.where((s) => s['reviewStatus'] == 'APPROVED').length} approved',
              ),
            ),
            Chip(
              label: Text(pack!['isAnimated'] == true ? 'Animated' : 'Static'),
            ),
            Chip(label: Text(pack!['isPublic'] == true ? 'Public' : 'Private')),
          ],
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            pack!['canExport'] == true
                ? Icons.check_circle_outline
                : Icons.info_outline,
          ),
          title: Text(
            pack!['canExport'] == true
                ? 'Ready to export'
                : 'Export needs at least 3 eligible stickers',
          ),
          subtitle: pack!['requiresApproval'] == true
              ? const Text('Only approved stickers are exported.')
              : null,
        ),
        if (latestActivity != null)
          FutureBuilder(
            future: latestActivity,
            builder: (_, snap) {
              if (!snap.hasData) return const SizedBox.shrink();
              final entries = objects(snap.data);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history),
                title: const Text('Latest activity'),
                subtitle: Text(
                  entries.isEmpty
                      ? 'No activity yet'
                      : '${entries.first['action']} · ${entries.first['createdAt']}',
                ),
                onTap: () => context.go('/app/packs/${widget.id}/activity'),
              );
            },
          ),
      ],
    );
  }

  Widget activity() =>
      ActivityPanel(store: s, packId: widget.id, manage: manage);
}
