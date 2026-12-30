import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/native_bridge.dart';
import '../core/store.dart';
import 'app_update.dart';
import 'auth_screens.dart';
import 'common.dart';
import 'pack.dart';
import 'settings.dart';
import 'import_stickers.dart';

GoRouter createFoundryRouter(FoundryStore store, {String? initialLocation}) {
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: store,
    redirect: (_, state) {
      if (!store.initialized) return null;
      final path = state.uri.path;
      if (path == '/') return store.user == null ? '/login' : '/app/packs';
      final protected = path == '/app' || path.startsWith('/app/');
      if (protected && store.user == null) {
        return Uri(
          path: '/login',
          queryParameters: {'next': state.uri.toString()},
        ).toString();
      }
      if (path == '/login' && store.user != null) {
        final next = Uri.tryParse(state.uri.queryParameters['next'] ?? '');
        return next != null &&
                !next.hasScheme &&
                next.host.isEmpty &&
                (next.path.startsWith('/app/') ||
                    next.path.startsWith('/share/'))
            ? next.toString()
            : '/app/packs';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Home(store: store),
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => Home(store: store),
      ),
      GoRoute(
        path: '/app/packs',
        builder: (_, state) =>
            Home(store: store, parameters: state.uri.queryParameters),
        routes: [
          GoRoute(
            path: ':id/:tab',
            builder: (_, state) => PackScreen(
              store: store,
              id: state.pathParameters['id']!,
              section: state.pathParameters['tab']!,
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/discover',
        builder: (_, state) => Home(
          store: store,
          initialTab: 1,
          parameters: state.uri.queryParameters,
        ),
      ),
      GoRoute(
        path: '/app/settings/:section',
        builder: (_, state) => Home(
          store: store,
          initialTab: 2,
          settingsSection: state.pathParameters['section']!,
        ),
      ),
      GoRoute(
        path: '/app/teams/:id',
        builder: (_, state) => Home(
          store: store,
          initialTab: 2,
          teamId: state.pathParameters['id'],
        ),
      ),
      GoRoute(
        path: '/share/:id',
        builder: (_, state) => PackScreen(
          store: store,
          id: state.pathParameters['id']!,
          public: true,
        ),
      ),
      GoRoute(
        path: '/reset-password',
        builder: (_, state) => ResetScreen(
          store: store,
          token: state.uri.queryParameters['token'] ?? '',
        ),
      ),
    ],
  );
}

class FoundryApp extends StatefulWidget {
  final FoundryStore store;
  const FoundryApp({super.key, required this.store});
  @override
  State<FoundryApp> createState() => _FoundryAppState();
}

class _FoundryAppState extends State<FoundryApp> {
  late final router = createFoundryRouter(widget.store);
  late final AppLifecycleListener lifecycle;
  @override
  void dispose() {
    lifecycle.dispose();
    router.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.store.initialize();
    lifecycle = AppLifecycleListener(onResume: widget.store.reconnect);
  }

  ThemeData theme(Brightness b) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff087f83),
      brightness: b,
    ),
    visualDensity: VisualDensity.compact,
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      isDense: true,
    ),
    cardTheme: const CardThemeData(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
    ),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) => MaterialApp.router(
      title: 'Sticker Foundry',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: widget.store.dark ? ThemeMode.dark : ThemeMode.light,
      routerConfig: router,
      builder: (_, child) => widget.store.initialized
          ? Stack(
              children: [
                child!,
                if (widget.store.busy)
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(),
                  ),
              ],
            )
          : const Scaffold(body: Center(child: CircularProgressIndicator())),
    ),
  );
}

class Home extends StatefulWidget {
  final FoundryStore store;
  final int initialTab;
  final Map<String, String> parameters;
  final String settingsSection;
  final String? teamId;
  const Home({
    super.key,
    required this.store,
    this.initialTab = 0,
    this.parameters = const {},
    this.settingsSection = 'account',
    this.teamId,
  });
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  FoundryStore get s => widget.store;
  late int tab;
  String query = '', filter = 'All', sort = 'Recent';
  final search = TextEditingController();
  Timer? searchDebounce;
  void readParameters() {
    tab = widget.initialTab;
    query = widget.parameters['q'] ?? '';
    filter =
        const {
          'public': 'Public',
          'private': 'Private',
          'ready': 'Ready',
          'needs-work': 'Needs work',
          'static': 'Static',
          'animated': 'Animated',
        }[widget.parameters['visibility']] ??
        'All';
    sort =
        const {
          'name': 'Name',
          'stickers': 'Sticker count',
        }[widget.parameters['sort']] ??
        'Recent';
    if (search.text != query) search.text = query;
  }

  @override
  void initState() {
    super.initState();
    readParameters();
    discoverAfterBuild();
  }

  @override
  void didUpdateWidget(covariant Home old) {
    super.didUpdateWidget(old);
    if (old.initialTab != widget.initialTab ||
        old.parameters.length != widget.parameters.length ||
        old.parameters.entries.any(
          (entry) => widget.parameters[entry.key] != entry.value,
        )) {
      readParameters();
      discoverAfterBuild();
    }
  }

  @override
  void dispose() {
    searchDebounce?.cancel();
    search.dispose();
    super.dispose();
  }

  void filters({
    String? q,
    String? visibility,
    String? ordering,
    bool replace = false,
  }) {
    final params = <String, String>{...widget.parameters};
    if (q != null) params['q'] = q;
    if (visibility != null) {
      params['visibility'] =
          const {
            'Public': 'public',
            'Private': 'private',
            'Ready': 'ready',
            'Needs work': 'needs-work',
            'Static': 'static',
            'Animated': 'animated',
          }[visibility] ??
          'all';
    }
    if (ordering != null) {
      params['sort'] =
          const {'Name': 'name', 'Sticker count': 'stickers'}[ordering] ??
          'updated';
    }
    params.removeWhere((k, v) => v.isEmpty || v == 'all' || v == 'updated');
    final url = Uri(
      path: tab == 1 ? '/discover' : '/app/packs',
      queryParameters: params.isEmpty ? null : params,
    ).toString();
    if (replace) {
      context.replace(url);
    } else {
      context.go(url);
    }
  }

  Future<void> discover({bool more = false}) => s.run(
    () => s.discover(
      query: query,
      show:
          const {
            'Ready': 'ready',
            'Needs work': 'needs-work',
            'Static': 'static',
            'Animated': 'animated',
          }[filter] ??
          'all',
      sort:
          const {'Name': 'name', 'Sticker count': 'stickers'}[sort] ??
          'updated',
      more: more,
    ),
  );
  void discoverAfterBuild() {
    if (tab != 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) discover();
    });
  }

  void select(int v) {
    context.go(
      v == 0
          ? '/app/packs'
          : v == 1
          ? '/discover'
          : '/app/settings/account',
    );
  }

  Future<void> create() async {
    final data = await formDialog(
      context,
      'Create pack',
      {'name': 'Name', 'publisher': 'Publisher', 'description': 'Description'},
      optional: {'description'},
      flags: ['isPublic', 'requiresApproval', 'isAnimated'],
      choiceLabels: {
        'teamId': {
          for (final team in s.teams)
            team['id'] as String: team['name'] as String,
        },
      },
      choices: {
        if (s.teams.isNotEmpty)
          'teamId': ['', ...s.teams.map((t) => t['id'] as String)],
      },
    );
    if (data == null) return;
    if (data['teamId'] == '') data.remove('teamId');
    await s.run(() async {
      final p = object(
        await s.api.request('packs', method: 'POST', data: data),
      );
      await s.refresh();
      if (mounted) context.go('/app/packs/${p['id']}/stickers');
    });
  }

  Future<void> handleSharedItems() async {
    if (s.pendingShared.isEmpty || s.offline || s.busy) return;
    final archive = s.pendingShared.where((item) => item.isWastickers).toList();
    if (archive.isNotEmpty) {
      final item = archive.first;
      await s.run(() async {
        final bytes = await NativeBridge.readSharedItem(item.id);
        final pack = await importWastickersArchive(s, bytes, item.name);
        await s.releaseSharedItem(item.id);
        if (mounted) context.go('/app/packs/${pack['id']}/stickers');
      });
      return;
    }
    final hasVideo = s.pendingShared.any((item) => item.isVideo);
    final targets = s.packs
        .where(
          (p) =>
              p['canEdit'] == true &&
              (!hasVideo || p['isAnimated'] == true) &&
              ((p['stickerCount'] as int?) ?? 0) < 30,
        )
        .toList();
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(
          hasVideo
              ? 'Add shared video to animated pack'
              : 'Add shared media to pack',
        ),
        children: [
          for (final p in targets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, p['id'] as String),
              child: Text(
                '${p['name']} (${p['stickerCount'] ?? 0}/30${p['isAnimated'] == true ? ' · Animated' : ''})',
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, '__new__'),
            child: const Row(
              children: [
                Icon(Icons.add, size: 18),
                SizedBox(width: 8),
                Text('Create new pack'),
              ],
            ),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == '__new__') {
      final data = await formDialog(
        context,
        'Create pack',
        {'name': 'Name', 'publisher': 'Publisher'},
        values: {'isAnimated': hasVideo},
        flags: ['isPublic', 'requiresApproval', 'isAnimated'],
      );
      if (data == null || !mounted) return;
      if (hasVideo) data['isAnimated'] = true;
      await s.run(() async {
        final p = object(
          await s.api.request('packs', method: 'POST', data: data),
        );
        await s.refresh();
        s.pendingSharePackId = p['id'] as String;
        if (mounted) context.go('/app/packs/${p['id']}/stickers');
      });
      return;
    }
    s.pendingSharePackId = choice;
    context.go('/app/packs/$choice/stickers');
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: s, builder: (_, _) => content(context));
  Widget content(BuildContext context) {
    if (s.user == null && tab != 1) {
      return AuthScreen(store: s, browse: () => select(1));
    }
    final wide = MediaQuery.sizeOf(context).width >= 850;
    const destinations = [
      NavigationDestination(
        icon: Icon(Icons.collections_outlined),
        label: 'Library',
      ),
      NavigationDestination(
        icon: Icon(Icons.explore_outlined),
        label: 'Discover',
      ),
      NavigationDestination(icon: Icon(Icons.tune), label: 'Settings'),
    ];
    final content = tab == 2
        ? (widget.teamId != null
              ? TeamScreen(store: s, id: widget.teamId!)
              : SettingsScreen(store: s, section: widget.settingsSection))
        : Column(
            children: [
              if (tab == 0 && s.pendingShared.isNotEmpty && !s.offline)
                MaterialBanner(
                  content: Text(
                    s.pendingShared.any((item) => item.isWastickers)
                        ? 'A shared .wastickers pack is ready to import.'
                        : '${s.pendingShared.length} shared ${s.pendingShared.length == 1 ? 'file is' : 'files are'} ready to add to a pack.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => s.clearSharedItems(),
                      child: const Text('Discard'),
                    ),
                    TextButton(
                      onPressed: handleSharedItems,
                      child: Text(
                        s.pendingShared.any((item) => item.isWastickers)
                            ? 'Import pack'
                            : 'Choose pack',
                      ),
                    ),
                  ],
                ),
              if (tab == 0 && s.updateBanner)
                MaterialBanner(
                  content: Text(
                    'Sticker Foundry ${s.update!.version} is available.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: s.skipUpdate,
                      child: const Text('Skip'),
                    ),
                    TextButton(
                      onPressed: () => showAppUpdate(context, s),
                      child: const Text('See update'),
                    ),
                  ],
                ),
              if (tab == 0 && s.recoveredPhoto != null)
                MaterialBanner(
                  content: const Text(
                    'An interrupted image selection is ready to continue.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => s.clearPhotoRecovery(),
                      child: const Text('Discard'),
                    ),
                    TextButton(
                      onPressed: () => context.go(
                        '/app/packs/${s.recoveredPhoto!.packId}/stickers',
                      ),
                      child: const Text('Open pack'),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    if (tab == 0)
                      IconButton(
                        tooltip: 'Import stickers',
                        icon: const Icon(Icons.drive_folder_upload_outlined),
                        onPressed: s.offline || s.busy
                            ? null
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      ImportStickersScreen(store: s),
                                ),
                              ),
                      ),
                    Expanded(
                      child: TextField(
                        controller: search,
                        decoration: const InputDecoration(
                          hintText: 'Search packs',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (v) {
                          setState(() => query = v);
                          searchDebounce?.cancel();
                          searchDebounce = Timer(
                            const Duration(milliseconds: 220),
                            () {
                              if (mounted) filters(q: v, replace: true);
                            },
                          );
                        },
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Filter',
                      icon: const Icon(Icons.filter_list),
                      onSelected: (v) => filters(visibility: v),
                      itemBuilder: (_) =>
                          [
                                'All',
                                'Static',
                                'Animated',
                                if (tab == 0) ...['Public', 'Private'],
                                'Ready',
                                'Needs work',
                              ]
                              .map(
                                (v) => CheckedPopupMenuItem(
                                  value: v,
                                  checked: filter == v,
                                  child: Text(v),
                                ),
                              )
                              .toList(),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Sort',
                      icon: const Icon(Icons.sort),
                      onSelected: (v) => filters(ordering: v),
                      itemBuilder: (_) => ['Recent', 'Name', 'Sticker count']
                          .map(
                            (v) => CheckedPopupMenuItem(
                              value: v,
                              checked: sort == v,
                              child: Text(v),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (_) {
                    // The server already searched, filtered and sorted public packs.
                    final rows = (tab == 1 ? s.publicPacks : s.library)
                        .where(
                          (p) =>
                              tab == 1 ||
                              '${p['name']} ${p['publisher']} ${p['description']}'
                                      .toLowerCase()
                                      .contains(query.toLowerCase()) &&
                                  (filter == 'All' ||
                                      filter == 'Ready' &&
                                          (p['canExport'] == true ||
                                              p['canExport'] == null &&
                                                  (p['stickerCount'] ?? 0) >=
                                                      3) ||
                                      filter == 'Needs work' &&
                                          (p['canExport'] == false ||
                                              p['canExport'] == null &&
                                                  (p['stickerCount'] ?? 0) <
                                                      3) ||
                                      filter == 'Animated' &&
                                          p['isAnimated'] == true ||
                                      filter == 'Static' &&
                                          p['isAnimated'] != true ||
                                      filter == 'Public' &&
                                          p['isPublic'] == true ||
                                      filter == 'Private' &&
                                          p['isPublic'] != true),
                        )
                        .toList();
                    if (tab == 0) {
                      rows.sort(
                        (a, b) => sort == 'Name'
                            ? '${a['name']}'.compareTo('${b['name']}')
                            : sort == 'Sticker count'
                            ? ((b['stickerCount'] ?? 0) as num).compareTo(
                                (a['stickerCount'] ?? 0) as num,
                              )
                            : '${b['updatedAt']}'.compareTo(
                                '${a['updatedAt']}',
                              ),
                      );
                    }
                    final more = tab == 1 && s.morePublicPacks;
                    if (rows.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.auto_awesome_outlined, size: 48),
                            const SizedBox(height: 12),
                            Text(
                              query.isEmpty
                                  ? 'Your next sticker pack starts here'
                                  : 'No matching packs',
                            ),
                            if (tab == 0)
                              TextButton.icon(
                                onPressed: s.offline ? null : create,
                                icon: const Icon(Icons.add),
                                label: const Text('Create pack'),
                              ),
                          ],
                        ),
                      );
                    }
                    return RefreshIndicator(
                      onRefresh: tab == 1 ? discover : () => s.run(s.refresh),
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 330,
                              mainAxisExtent: 145,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                        itemCount: rows.length + (more ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (i == rows.length) {
                            return Center(
                              child: OutlinedButton.icon(
                                onPressed: s.busy
                                    ? null
                                    : () => discover(more: true),
                                icon: const Icon(Icons.expand_more),
                                label: const Text('Load more packs'),
                              ),
                            );
                          }
                          final p = rows[i];
                          return Card(
                            child: InkWell(
                              onTap: () => context.go(
                                tab == 1
                                    ? '/share/${p['id']}'
                                    : '/app/packs/${p['id']}/stickers',
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: 40,
                                          height: 40,
                                          child: FutureBuilder(
                                            future: s.cover(
                                              p,
                                              public: tab == 1,
                                            ),
                                            builder: (_, image) => image.hasData
                                                ? Image.memory(
                                                    image.data!,
                                                    fit: BoxFit.contain,
                                                    errorBuilder: (_, _, _) =>
                                                        const Icon(
                                                          Icons.auto_awesome,
                                                        ),
                                                  )
                                                : Icon(
                                                    p['isAnimated'] == true
                                                        ? Icons.gif_box_outlined
                                                        : Icons.auto_awesome,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .primary,
                                                  ),
                                          ),
                                        ),
                                        const Spacer(),
                                        if (s.cached.containsKey(p['id']))
                                          const Tooltip(
                                            message: 'Available offline',
                                            child: Icon(
                                              Icons.offline_pin_outlined,
                                              size: 18,
                                            ),
                                          ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          p['isPublic'] == true
                                              ? Icons.public
                                              : Icons.lock_outline,
                                          size: 18,
                                        ),
                                      ],
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${p['name']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${p['publisher']} · ${p['stickerCount'] ?? (p['stickers'] as List?)?.length ?? 0} stickers',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tab == 0
              ? 'Your library'
              : tab == 1
              ? 'Discover'
              : s.instanceName,
        ),
        actions: [
          if (s.user != null && tab != 2)
            action(
              Icons.sync,
              'Download packs for offline use',
              s.busy || s.offline
                  ? null
                  : () => s.run(s.sync, success: 'Packs are available offline'),
            ),
          if (s.user == null)
            TextButton(
              onPressed: () => select(0),
              child: const Text('Sign in'),
            ),
        ],
      ),
      body: Column(
        children: [
          messages(s),
          Expanded(
            child: Row(
              children: [
                if (wide)
                  NavigationRail(
                    selectedIndex: tab,
                    onDestinationSelected: select,
                    labelType: NavigationRailLabelType.all,
                    destinations: destinations
                        .map(
                          (d) => NavigationRailDestination(
                            icon: d.icon,
                            label: Text(d.label),
                          ),
                        )
                        .toList(),
                  ),
                Expanded(child: content),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: select,
              destinations: destinations,
            ),
      floatingActionButton: tab == 0
          ? FloatingActionButton(
              onPressed: s.offline || s.busy ? null : create,
              tooltip: 'Create pack',
              child: const Icon(Icons.add),
            )
          : null,
    );
  }
}
