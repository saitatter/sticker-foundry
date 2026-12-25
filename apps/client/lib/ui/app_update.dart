import 'package:material_ui/material_ui.dart';

import '../core/native_bridge.dart';
import '../core/store.dart';

Future<void> showAppUpdate(BuildContext context, FoundryStore store) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(store: store),
    );

class _UpdateDialog extends StatefulWidget {
  final FoundryStore store;
  const _UpdateDialog({required this.store});
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  String? message;

  Future<void> install() async {
    setState(() => message = null);
    final result = await widget.store.installUpdate();
    if (mounted) setState(() => message = result);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final s = widget.store, update = s.update!;
      final progress = s.updateProgress ?? 0;
      return PopScope(
        canPop: !s.installing,
        child: AlertDialog(
          title: Text('Update to ${update.version}'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: SingleChildScrollView(child: Text(update.notes)),
                ),
                const SizedBox(height: 16),
                if (s.installing) ...[
                  LinearProgressIndicator(
                    value: progress < 1 ? progress : null,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    progress < 1
                        ? 'Downloading ${(progress * 100).round()}%'
                        : 'Confirm the installation when Android asks.',
                  ),
                ] else
                  Text(
                    message ??
                        '${(update.size / 1048576).round()} MB. Your account and downloaded packs stay on this device.',
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: s.installing
                  ? NativeBridge.cancelUpdate
                  : () => Navigator.pop(context),
              child: Text(s.installing ? 'Cancel' : 'Close'),
            ),
            FilledButton(
              onPressed: s.installing ? null : install,
              child: const Text('Update'),
            ),
          ],
        ),
      );
    },
  );
}

/// The settings rows; empty where the app cannot replace itself.
List<Widget> updateSettings(BuildContext context, FoundryStore s) => [
  if (s.updatable) ...[
    ListTile(
      leading: const Icon(Icons.system_update_outlined),
      title: Text(
        s.update == null
            ? 'Check for app updates'
            : 'Update to ${s.update!.version}',
      ),
      subtitle: Text('Installed version ${s.appVersion}'),
      onTap: () async {
        if (s.update == null) {
          await s.run(() async {
            if (await s.checkForUpdate() == null) {
              s.notice = 'You have the latest version';
            }
          });
        }
        if (s.update != null && context.mounted) {
          await showAppUpdate(context, s);
        }
      },
    ),
    SwitchListTile(
      secondary: const Icon(Icons.update),
      title: const Text('Check for updates on start'),
      subtitle: const Text('Asks GitHub for the latest release'),
      value: s.autoUpdate,
      onChanged: s.setAutoUpdate,
    ),
  ],
];
