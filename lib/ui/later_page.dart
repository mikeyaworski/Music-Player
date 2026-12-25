import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/later.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'theme.dart';

/// Songs to download some other time. Each one links to a YouTube search.
class LaterPage extends StatefulWidget {
  const LaterPage({super.key});
  @override
  State<LaterPage> createState() => _LaterPageState();
}

class _LaterPageState extends State<LaterPage> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  // Only made again when the library has changed.
  List<Song>? _finderFor;
  SongFinder _finder = SongFinder(const []);

  Song? _downloaded(String song) {
    final songs = AppScope.of(context).library.songs;
    if (!identical(songs, _finderFor)) {
      _finderFor = songs;
      _finder = SongFinder(songs);
    }
    return _finder.find(song);
  }

  Widget _status(String song) {
    final have = _downloaded(song);
    if (have == null) {
      return const Text(
        'Search on YouTube',
        style: TextStyle(color: Grays.faint),
      );
    }
    final name = have.artist.isEmpty
        ? have.title
        : '${have.artist} - ${have.title}';
    return Text.rich(
      TextSpan(
        children: [
          const WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(Icons.check_circle_rounded, size: 16, color: _have),
            ),
          ),
          TextSpan(text: 'Already downloaded: $name'),
        ],
      ),
      style: const TextStyle(color: _have),
    );
  }

  static const _have = Color(0xFF5FD38A);

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add() {
    final app = AppScope.of(context), song = _text.text.trim();
    _focus.requestFocus(); // Ready for the next one.
    if (song.isEmpty) return;
    var added = false;
    if (!app.tryEdit(() => added = app.later.add([song]))) return;
    if (!added) app.say('That\'s already on the list');
    _text.clear();
  }

  Future<void> _search(String song) async {
    final app = AppScope.of(context);
    try {
      if (await platform.searchYoutube(song)) return;
    } on PlatformException {
      // Reported below.
    }
    app.say('Couldn\'t open the browser');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: Listenable.merge([app.later, app.library]),
      builder: (context, _) {
        final songs = app.later.songs;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _add(),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                        hintText: 'Song name, artist, anything you remember',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(onPressed: _add, child: const Text('Add')),
                ],
              ),
            ),
            Expanded(
              child: songs.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Heard a song you want? Add it here, and look it up '
                          'on YouTube later.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : Material(
                      type: MaterialType.transparency,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        itemCount: songs.length,
                        itemBuilder: (_, i) => ListTile(
                          title: Text(
                            songs[i],
                            style: TextStyle(
                              color: accent,
                              decoration: TextDecoration.underline,
                              decorationColor: accent,
                            ),
                          ),
                          subtitle: _status(songs[i]),
                          onTap: () => _search(songs[i]),
                          trailing: IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.close_rounded, size: 20),
                            onPressed: () =>
                                app.tryEdit(() => app.later.remove(songs[i])),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}
