import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/backup.dart';
import '../platform.dart' as platform;

Future<void> exportBackup(BuildContext context) async {
  final app = AppScope.of(context);
  final day = DateTime.now().toIso8601String().substring(0, 10);
  try {
    final saved = await platform.saveZip(
      'Music Player backup $day.zip',
      app.makeBackup(),
    );
    if (saved) app.say('Playlists and settings exported');
  } on FileSystemException catch (e) {
    app.say('Couldn\'t export: ${e.osError?.message ?? e.message}');
  } on PlatformException catch (e) {
    app.say('Couldn\'t export: ${e.message}');
  }
}

Future<void> importBackup(BuildContext context) async {
  final app = AppScope.of(context);
  final Backup backup;
  try {
    final zip = await platform.openZip();
    if (zip == null) return;
    backup = Backup.fromZip(zip, app.library.root!);
  } on FormatException {
    return app.say('That isn\'t a Music Player export, or it is damaged.');
  } on FileSystemException catch (e) {
    return app.say('Couldn\'t import: ${e.osError?.message ?? e.message}');
  } on PlatformException catch (e) {
    return app.say('Couldn\'t import: ${e.message}');
  }
  if (!context.mounted) return;

  String playlists(int n) => n == 1 ? '1 playlist' : '$n playlists';
  final n = backup.playlists.length;
  final differing = app.playlists.differing(backup.playlists);
  final replace = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Import ${playlists(n)} and settings?'),
      content: SingleChildScrollView(
        child: Text(
          differing.isEmpty
              ? 'None of your playlists will change.'
              : '${playlists(differing.length)} here '
                    '${differing.length == 1 ? 'differs' : 'differ'} from '
                    'the import: ${differing.join(', ')}.\n\n'
                    'Merging adds the missing songs at the end. Replacing '
                    'uses the imported version instead of yours. Your other '
                    'playlists stay either way.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (differing.isNotEmpty)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(differing.isEmpty ? 'Import' : 'Merge'),
        ),
      ],
    ),
  );
  if (replace != null) app.restoreBackup(backup, replace: replace);
}
