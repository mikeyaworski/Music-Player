import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/nearby.dart';
import '../core/remote_secret.dart';
import 'theme.dart';

/// Opens the list of devices. Only there while [AppModel.remote] is on.
class DevicesButton extends StatelessWidget {
  final double size;
  const DevicesButton({super.key, this.size = 20});

  @override
  Widget build(BuildContext context) {
    final remote = AppScope.of(context).remote;
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) => IconButton(
        tooltip: 'Devices',
        iconSize: size,
        style: remote.target == null
            ? null
            : ButtonStyle(
                foregroundColor: WidgetStatePropertyAll(
                  Theme.of(context).colorScheme.primary,
                ),
              ),
        onPressed: () => showDevices(context),
        icon: const Icon(Icons.devices_rounded),
      ),
    );
  }
}

/// Says that another device is controlled. Nothing while it is this one.
class DeviceLine extends StatelessWidget {
  const DeviceLine({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppScope.of(context).remote,
    builder: (context, _) => _line(context),
  );

  Widget _line(BuildContext context) {
    final remote = AppScope.of(context).remote, target = remote.target;
    if (target == null) return const SizedBox.shrink();
    final color = remote.connected
        ? Theme.of(context).colorScheme.primary
        : Grays.faint;
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: panelRadius,
      onTap: () => showDevices(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.devices_rounded, size: 16, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                remote.connected
                    ? 'Controlling ${target.name}'
                    : 'Connecting to ${target.name}…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium!
                    .copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showDevices(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) {
    final remote = AppScope.of(context).remote;
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) {
        final target = remote.target;
        final others = remote.devices;
        // Also while it can't be reached for a moment.
        if (target != null && !others.any((d) => d.id == target.id)) {
          others.insert(0, target);
        }
        Widget row(String name, NearbyDevice? device) {
          final chosen = device?.id == target?.id;
          return ListTile(
            contentPadding: rowPadding,
            selected: chosen,
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: chosen && device != null && !remote.connected
                ? const Text('Connecting…')
                : null,
            trailing: chosen ? const Icon(Icons.check_rounded) : null,
            onTap: () {
              remote.choose(device);
              Navigator.pop(context);
            },
          );
        }

        return AlertDialog(
          scrollable: true,
          title: const Text('Devices'),
          contentPadding: rowsDialogPadding,
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row('This device', null),
                for (final d in others) row(d.name, d),
                if (others.isEmpty)
                  Padding(
                    padding: rowPadding.copyWith(top: 12),
                    child: Text(
                      remote.problem ??
                          'No others found yet. Open the app on another device '
                              'on the same Wi-Fi, and turn on "Control other '
                              'devices" in its settings too.',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  },
);

/// The switch for all of this, and the secret.
class RemoteSettings extends StatelessWidget {
  const RemoteSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), remote = app.remote;
    return ListenableBuilder(
      listenable: Listenable.merge([remote, remote.secret]),
      builder: (context, _) {
        final value = remote.secret.value;
        return Column(
          children: [
            SwitchListTile(
              contentPadding: rowPadding,
              title: const Text('Control other devices'),
              subtitle: const Text(
                'Your devices on the same Wi-Fi can show and control what '
                'the others play. Turn it on for each of them.',
              ),
              value: remote.on,
              onChanged: app.setRemote,
            ),
            if (remote.on)
              ListTile(
                contentPadding: rowPadding.copyWith(right: 4),
                title: const Text('Secret'),
                subtitle: Text(
                  remote.problem ??
                      (value == null
                          ? 'The one in the music folder is too short. '
                                'Enter another.'
                          : 'Only devices with the same secret find each '
                                'other. It is in the music folder, so devices '
                                'that sync that have it already.'),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Copy the secret',
                      iconSize: 20,
                      onPressed: value == null
                          ? null
                          : () {
                              Clipboard.setData(ClipboardData(text: value));
                              app.say('Copied the secret');
                            },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                    IconButton(
                      tooltip: 'Enter a secret',
                      iconSize: 20,
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const _SecretDialog(),
                      ),
                      icon: const Icon(Icons.edit_rounded),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SecretDialog extends StatefulWidget {
  const _SecretDialog();
  @override
  State<_SecretDialog> createState() => _SecretDialogState();
}

class _SecretDialogState extends State<_SecretDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    if (!RemoteSecret.isGood(_text.text)) return;
    final app = AppScope.of(context);
    if (app.tryEdit(() => app.remote.secret.set(_text.text))) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Enter a secret'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _text,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          hintText: 'Paste the one of your other device',
          helperText: 'At least ${RemoteSecret.minLength} characters',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: RemoteSecret.isGood(_text.text) ? _save : null,
        child: const Text('Save'),
      ),
    ],
  );
}
