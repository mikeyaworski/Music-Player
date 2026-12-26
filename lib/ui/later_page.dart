import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/later.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'search_dialog.dart';

/// Songs to download some other time. Each one links to a YouTube search, and
/// can be searched for and imported right here where the importer works.
class LaterPage extends StatefulWidget {
  final ScrollController scroll;
  const LaterPage(this.scroll, {super.key});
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

  /// The song in the library that this one seems to be, ready to play.
  Widget? _status(String song) {
    final have = _downloaded(song);
    if (have == null) return null;
    final name = have.artist.isEmpty
        ? have.title
        : '${have.artist} - ${have.title}';
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 6, right: 6),
          child: Icon(Icons.check_circle_rounded, size: 16, color: _have),
        ),
        const Text('Already downloaded:', style: TextStyle(color: _have)),
        _Link(
          tooltip: 'Play',
          onTap: () => _play(have),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.play_arrow_rounded, size: 20, color: _have),
              const SizedBox(width: 2),
              Flexible(
                child: Text(name, style: const TextStyle(color: _have)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Goes on with the rest of the library afterwards, as on the Songs page.
  void _play(Song song) {
    final app = AppScope.of(context), songs = app.library.songs;
    final at = songs.indexWhere((s) => s.path == song.path);
    if (at >= 0) app.player.playFrom(songs, at);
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

  void _search(String song) =>
      AppScope.of(context).openLink(platform.youtubeSearch(song));

  Widget _buttons(String song) {
    final app = AppScope.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (platform.isDesktopWindows)
          IconButton(
            tooltip: 'Search and import',
            icon: const Icon(Icons.search_rounded, size: 20),
            onPressed: () => searchAndImport(context, song),
          ),
        IconButton(
          tooltip: 'Remove',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => app.tryEdit(() => app.later.remove(song)),
        ),
      ],
    );
  }

  Widget _row(String song, Color accent) {
    // The buttons are level with the name, also if there is more below it.
    const height = 40.0;
    final buttons = SizedBox(height: height, child: _buttons(song));
    // Next to the name, as the other side can be far away. On a phone it isn't.
    final phone = platform.isPhone;
    return Padding(
      padding: EdgeInsets.fromLTRB(phone ? 16 : 4, 4, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!phone) ...[buttons, const SizedBox(width: 4)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  constraints: const BoxConstraints(minHeight: height),
                  alignment: Alignment.centerLeft,
                  child: _Link(
                    tooltip: 'Search on YouTube',
                    onTap: () => _search(song),
                    child: Text(
                      song,
                      style: Theme.of(context).textTheme.bodyLarge!.copyWith(
                        color: accent,
                        decoration: TextDecoration.underline,
                        decorationColor: accent,
                      ),
                    ),
                  ),
                ),
                ?_status(song),
              ],
            ),
          ),
          if (phone) buttons,
        ],
      ),
    );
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
                        controller: widget.scroll,
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        itemCount: songs.length,
                        itemBuilder: (_, i) => _row(songs[i], accent),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Only as big as its text, so that it isn't clicked by accident.
class _Link extends StatelessWidget {
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  const _Link({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: child,
      ),
    ),
  );
}
