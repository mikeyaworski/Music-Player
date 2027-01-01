import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../platform.dart' as platform;
import 'devices.dart';
import 'shortcuts_dialog.dart';
import 'termux_setup.dart';
import 'theme.dart';
import 'update.dart';

Future<void> showSettings(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) {
    final app = AppScope.of(context);
    return StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        scrollable: true, // For small windows.
        title: const Text('Settings'),
        contentPadding: rowsDialogPadding,
        content: SizedBox(
          width: 404,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: rowPadding,
                child: Text(
                  'Accent color',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: rowPadding,
                child: Wrap(
                  spacing: 12,
                  children: [
                    for (final a in Accent.values)
                      IconButton(
                        tooltip: a.label,
                        isSelected: a == app.accent.value,
                        style: ButtonStyle(
                          backgroundColor: WidgetStatePropertyAll(a.color),
                          foregroundColor: WidgetStatePropertyAll(a.onColor),
                        ),
                        icon: const SizedBox.square(dimension: 24),
                        selectedIcon: const Icon(Icons.check_rounded),
                        onPressed: () => setState(() => app.setAccent(a)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SwitchListTile(
                contentPadding: rowPadding,
                title: const Text('Normalize volume'),
                subtitle: const Text(
                  'Plays quiet and loud songs at the same level. '
                  'Your files aren\'t changed.',
                ),
                value: app.loudness.enabled,
                onChanged: (on) => setState(() => app.setNormalize(on)),
              ),
              SwitchListTile(
                contentPadding: rowPadding,
                title: const Text('Skip silence'),
                subtitle: const Text(
                  'Leaves out silence at the start and end of songs. '
                  'Your files aren\'t changed.',
                ),
                value: app.loudness.skipSilence,
                onChanged: (on) => setState(() => app.setSkipSilence(on)),
              ),
              if (platform.isDesktopWindows)
                SwitchListTile(
                  contentPadding: rowPadding,
                  title: const Text('Always use media keys'),
                  subtitle: const Text(
                    'Play, next and previous keys control Music Player, even '
                    'while another player is running.',
                  ),
                  value: app.ownMediaKeys,
                  onChanged: (on) => setState(() => app.setOwnMediaKeys(on)),
                ),
              SwitchListTile(
                contentPadding: rowPadding,
                title: const Text('Hide song outside the app'),
                subtitle: Text(
                  platform.isPhone
                      ? 'The lock screen, notifications and Android Auto show '
                            'the buttons, but not what is playing.'
                      : platform.isDesktopWindows
                      ? 'The media overlay and lock screen of Windows show '
                            'the buttons, but not what is playing.'
                      : 'Control Center shows the buttons, but not what is '
                            'playing.',
                ),
                value: app.player.songHidden,
                onChanged: (on) => setState(() => app.setHideSong(on)),
              ),
              const RemoteSettings(),
              if (app.termux case final termux?)
                ListTile(
                  contentPadding: rowPadding,
                  title: const Text('Set up importing'),
                  subtitle: const Text('Songs are downloaded with Termux.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showTermuxSetup(context, termux),
                ),
              if (!platform.isPhone)
                ListTile(
                  contentPadding: rowPadding,
                  title: const Text('Keyboard shortcuts'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showShortcuts(context),
                ),
              if (app.updater case final updater?) ...[
                SwitchListTile(
                  contentPadding: rowPadding,
                  title: const Text('Check for updates'),
                  subtitle: const Text(
                    'Looks for new versions on GitHub and tells you. Nothing '
                    'is downloaded until you say so.',
                  ),
                  value: app.checkUpdates,
                  onChanged: (on) => setState(() => app.setCheckUpdates(on)),
                ),
                Padding(padding: rowPadding, child: UpdateStatus(updater)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  },
);
