// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

/// Stands in for yt-dlp and ffmpeg: a playlist of four, one of them twice.
void main(List<String> args) {
  final fixtures = File.fromUri(Platform.script).parent.path;
  if (args.last.endsWith('version')) return print('fake');
  if (args.first == 'ffmpeg') {
    File(args[args.indexOf('-i') + 1]).copySync(args.last);
  } else if (args.contains('--dump-single-json')) {
    print(
      jsonEncode({
        'title': 'Favorites',
        'entries': [
          for (final n in [4, 2, 1, 2, 3])
            {'id': 'video00000$n', 'title': '$n'},
        ],
      }),
    );
  } else {
    final id = args.last.split('=').last;
    File('$fixtures/a.m4a').copySync('$id.m4a');
    File('$id.info.json')
        .writeAsStringSync(jsonEncode({'id': id, 'title': 'Song $id'}));
  }
}
