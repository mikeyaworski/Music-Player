import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../platform.dart' as platform;
import 'shortcuts_dialog.dart';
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
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Accent color',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              Wrap(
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
              const SizedBox(height: 20),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Normalize volume'),
                subtitle: const Text(
                  'Plays quiet and loud songs at the same level. '
                  'Your files aren\'t changed.',
                ),
                value: app.loudness.enabled,
                onChanged: (on) => setState(() => app.setNormalize(on)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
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
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Always use media keys'),
                  subtitle: const Text(
                    'Play, next and previous keys control Music Player, even '
                    'while another player is running.',
                  ),
                  value: app.ownMediaKeys,
                  onChanged: (on) => setState(() => app.setOwnMediaKeys(on)),
                ),
              if (!platform.isPhone)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keyboard shortcuts'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showShortcuts(context),
                ),
              if (app.updater case final updater?) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Check for updates'),
                  subtitle: const Text(
                    'Looks for new versions on GitHub and tells you. Nothing '
                    'is downloaded until you say so.',
                  ),
                  value: app.checkUpdates,
                  onChanged: (on) => setState(() => app.setCheckUpdates(on)),
                ),
                UpdateStatus(updater),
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
