import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/updater.dart';
import '../platform.dart' as platform;

/// Shown at the top once there is a newer version.
class UpdateButton extends StatelessWidget {
  final Updater updater;
  final bool narrow;
  const UpdateButton(this.updater, {super.key, required this.narrow});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      if (updater.stage == UpdateStage.none) return const SizedBox.shrink();
      final label = switch (updater.stage) {
        UpdateStage.downloading => 'Updating…',
        UpdateStage.installed => 'Restart to update',
        _ => 'Update available',
      };
      void open() => showUpdate(context, updater);
      if (narrow) {
        return IconButton(
          tooltip: label,
          color: Theme.of(context).colorScheme.primary,
          onPressed: open,
          icon: const Icon(Icons.system_update_alt_rounded, size: 22),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilledButton(onPressed: open, child: Text(label)),
      );
    },
  );
}

Future<void> showUpdate(BuildContext context, Updater updater) =>
    showDialog<void>(context: context, builder: (_) => _UpdateDialog(updater));

class _UpdateDialog extends StatefulWidget {
  final Updater updater;
  const _UpdateDialog(this.updater);
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  String? _error;

  Future<void> _go() async {
    setState(() => _error = null);
    final error = await AppScope.of(context).continueUpdate();
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), updater = widget.updater;
    return ListenableBuilder(
      listenable: Listenable.merge([updater, app.importer]),
      builder: (context, _) {
        final installed = updater.stage == UpdateStage.installed;
        final downloading = updater.stage == UpdateStage.downloading;
        // Restarting would cut off the import.
        final importing = installed && app.importer.running;
        return AlertDialog(
          title: Text('Version ${updater.latest}'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (updater.stage) {
                  UpdateStage.installed when importing =>
                    'It\'s installed. Restart once the YouTube import has '
                        'finished.',
                  UpdateStage.installed =>
                    'It\'s installed. Restart now, or it runs the next time '
                        'you open Music Player.',
                  UpdateStage.downloading when updater.progress >= 1 =>
                    'Installing…',
                  UpdateStage.downloading => 'Downloading…',
                  _ =>
                    'There is a newer version. You have ${updater.version}.'
                        '${platform.isPhone ? ' Android closes the app to install it.' : ''}',
                }),
                if (updater.page case final page?) ...[
                  const SizedBox(height: 16),
                  Text('Release', style: _faint(context)),
                  _Link(page),
                ],
                if (updater.download case final download?) ...[
                  const SizedBox(height: 12),
                  Text(
                    installed
                        ? 'Installed from'
                        : downloading
                        ? 'Downloading from'
                        : 'Download',
                    style: _faint(context),
                  ),
                  SelectableText('$download'),
                ],
                if (downloading) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: updater.progress),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(downloading ? 'Hide' : 'Later'),
            ),
            FilledButton(
              onPressed: downloading || importing ? null : _go,
              child: Text(installed ? 'Restart now' : 'Update'),
            ),
          ],
        );
      },
    );
  }
}

TextStyle _faint(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall!
        .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

/// An address that opens in the browser.
class _Link extends StatelessWidget {
  final Uri link;
  const _Link(this.link);

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Semantics(
      link: true,
      child: InkWell(
        // A box right around the text would touch it. The line below is enough.
        hoverColor: Colors.transparent,
        mouseCursor: SystemMouseCursors.click,
        onTap: () => AppScope.of(context).openLink(link),
        child: Text(
          '$link',
          style: TextStyle(
            color: color,
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        ),
      ),
    );
  }
}

/// This version, and a button to look for a newer one.
class UpdateStatus extends StatefulWidget {
  final Updater updater;
  const UpdateStatus(this.updater, {super.key});
  @override
  State<UpdateStatus> createState() => _UpdateStatusState();
}

class _UpdateStatusState extends State<UpdateStatus> {
  String _result = '';

  Future<void> _check() async {
    final error = await widget.updater.check();
    if (mounted) setState(() => _result = error ?? 'You have the newest one.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.updater,
    builder: (context, _) {
      final u = widget.updater, found = u.stage != UpdateStage.none;
      final news = u.checking
          ? 'Looking…'
          : found
          ? '${u.latest} is available.'
          : _result;
      return Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Version ${u.version}. $news',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (u.page case final page? when found) _Link(page),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: u.checking
                ? null
                : found
                ? () => showUpdate(context, u)
                : _check,
            child: Text(found ? 'Update…' : 'Check now'),
          ),
        ],
      );
    },
  );
}
