import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/importer.dart';
import '../core/song.dart';
import '../core/youtube_search.dart';
import '../platform.dart' as platform;
import 'dialogs.dart';
import 'termux_setup.dart';
import 'theme.dart';
import 'tool_log.dart';

/// Looks [text] up on YouTube, and imports the result that the user picks.
/// Without any, the user first types what to look for.
Future<void> searchAndImport(BuildContext context, [String text = '']) async {
  if (!await readyToImport(context) || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _SearchDialog(text, title: 'Search and import'),
  );
}

/// The same, for something to take the place of [song]. The user decides about
/// that later, in the [ReplacementBar].
Future<void> replaceSong(BuildContext context, Song song) async {
  final app = AppScope.of(context);
  if (app.replacingSongs != null) {
    return app.say('First choose what to keep of the song you replaced before');
  }
  if (!await readyToImport(context) || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _SearchDialog(
      searchTextFor(song),
      title: 'Replace "${song.title}"',
      replacing: song,
    ),
  );
}

class _SearchDialog extends StatefulWidget {
  final String text, title;
  final Song? replacing;
  const _SearchDialog(this.text, {required this.title, this.replacing});
  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  late final AppModel _app = AppScope.of(context);
  late bool _music = _app.searchMusic;

  /// What to search for. The user can change it, for example to leave out a
  /// word that only brings up live versions.
  late final _text = TextEditingController(text: widget.text);

  /// What was last searched for, which everything in [_found] is about.
  late String _query = widget.text;

  /// Kept, so that switching back and forth doesn't ask YouTube again.
  final Map<bool, List<YoutubeResult>> _found = {};
  YoutubeSearch? _search;
  String? _problem;

  /// What yt-dlp said during each search.
  final Map<bool, List<String>> _logs = {};

  /// Whether the last thing done was an import rather than a search.
  bool _imported = false;

  /// Whether to show the log also when all went well.
  bool _showLog = false;

  List<String> get _log =>
      _imported ? _app.importer.log : _logs[_music] ?? const [];

  /// The video that is being imported from here.
  String? _importing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _look();
    });
  }

  @override
  void dispose() {
    _search?.cancel();
    _text.dispose();
    super.dispose();
  }

  /// Shows the results for what is in the text field, if there is anything.
  Future<void> _look() async {
    _search?.cancel();
    _search = null;
    final text = _text.text.trim();
    if (text.isNotEmpty && text != _query) {
      _query = text;
      _found.clear();
      _logs.clear();
    }
    setState(() {
      _problem = null;
      _imported = false;
    });
    if (_query.isEmpty || _found.containsKey(_music)) return;
    final music = _music, search = _search = _app.newSearch();
    _logs[music] = search.log;
    search.onLog = () {
      if (mounted && _search == search) setState(() {});
    };
    List<YoutubeResult>? results;
    String? problem;
    try {
      results = await search.run(_query, music: music);
    } on ImportProblem catch (e) {
      problem = e.message;
    }
    if (!mounted || _search != search) return; // Closed, or switched over.
    setState(() {
      _search = null;
      _problem = problem;
      if (results != null) _found[music] = results;
    });
  }

  /// Asks YouTube, also if the text is still the same.
  void _searchAgain() {
    if (_text.text.trim().isEmpty) return;
    _found.remove(_music);
    _look();
  }

  void _switch(bool music) {
    if (music == _music) return;
    _app.setSearchMusic(_music = music);
    _look();
  }

  Future<void> _import(YoutubeResult r) async {
    setState(() {
      _importing = r.id;
      _imported = true;
      _problem = null;
    });
    final song = widget.replacing;
    final done = await (song == null
        ? _app.importVideo(r.id, quiet: true)
        : _app.importReplacement(song, r.id));
    if (!mounted || !ModalRoute.of(context)!.isActive) {
      // It was hidden, or is just closing, so what came of it has to be told elsewhere.
      if (song != null) return;
      if (done) return _app.sayImported(_app.imported.first);
      if (_app.importer.problem case final problem?) _app.say(problem);
      return;
    }
    // The bar that asks what to keep takes over. Otherwise the result now has
    // buttons to play the song and to go to it.
    if (done && song != null) return Navigator.pop(context);
    setState(() {
      _importing = null;
      _problem = _app.importer.problem;
    });
  }

  /// For a result that is in the library already, as [song].
  Widget _here(Song song) {
    final player = _app.controls;
    final current = player.current?.path == song.path;
    final playing = current && player.playing;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconButton(
          tooltip: playing ? 'Pause' : 'Play',
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: () => current ? player.toggle() : player.playNow(song),
        ),
        IconButton(
          tooltip: 'Show in library',
          icon: const Icon(Icons.library_music_rounded, size: 20),
          onPressed: () {
            Navigator.pop(context);
            _app.showSong(song);
          },
        ),
      ],
    );
  }

  Widget _result(YoutubeResult r, Song? here) {
    final about = [
      if (here != null) 'In your library',
      if (r.by.isNotEmpty) r.by,
      if (r.album.isNotEmpty) r.album,
    ].join(' · ');
    final title = Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis);
    Widget faint(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Grays.faint),
    );
    final length = r.durationMs > 0 ? clock(r.durationMs) : '';
    final buttons = [
      IconButton(
        tooltip: 'Open on YouTube',
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        onPressed: () => _app.openLink(platform.youtubeVideo(r.id)),
      ),
      SizedBox(
        width: 104,
        child: here != null
            ? _here(here)
            : FilledButton.tonal(
                onPressed: _app.importer.running ? null : () => _import(r),
                child: const Text('Import'),
              ),
      ),
    ];
    if (platform.isPhone) {
      // There is no room for a title next to the buttons.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            Row(
              children: [
                Expanded(
                  child: faint(
                    [length, about].where((s) => s.isNotEmpty).join(' · '),
                  ),
                ),
                ...buttons,
              ],
            ),
          ],
        ),
      );
    }
    return ListTile(
      contentPadding: rowPadding,
      title: title,
      subtitle: about.isEmpty ? null : faint(about),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (length.isNotEmpty)
            Text(
              length,
              style: const TextStyle(color: Grays.faint, fontSize: 13),
            ),
          const SizedBox(width: 4),
          ...buttons,
        ],
      ),
    );
  }

  Widget _results() {
    final results = _found[_music];
    if (_search != null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (results == null) return const SizedBox();
    if (results.isEmpty) return const Center(child: Text('Nothing found.'));
    final have = {for (final s in _app.library.songs) ?youtubeIdOf(s.path): s};
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        // Still at the same place after an import.
        key: PageStorageKey((_query, _music)),
        children: [for (final r in results) _result(r, have[r.id])],
      ),
    );
  }

  Widget _progress() {
    final job = _app.importer;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(job.running ? job.status : 'Adding it to your library…'),
        const SizedBox(height: 14),
        LinearProgressIndicator(
          value: job.running && job.total > 0 ? job.progress : null,
          minHeight: 4,
          borderRadius: BorderRadius.circular(2),
          backgroundColor: Grays.raised,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final job = _app.importer, colors = Theme.of(context).colorScheme;
    final busy = _search != null || _importing != null;
    return ListenableBuilder(
      listenable: Listenable.merge([job, _app.library, _app.controls]),
      builder: (context, _) => AlertDialog(
        insetPadding: platform.isPhone ? const EdgeInsets.all(16) : null,
        title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 640,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _text,
                autofocus: widget.text.isEmpty,
                enabled: _importing == null,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchAgain(),
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  hintText: 'Search for',
                  suffixIcon: IconButton(
                    tooltip: 'Search',
                    icon: const Icon(Icons.search_rounded, size: 20),
                    onPressed: _importing == null ? _searchAgain : null,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: colors.primary,
                  selectedForegroundColor: colors.onPrimary,
                ),
                segments: const [
                  ButtonSegment(value: false, label: Text('YouTube')),
                  ButtonSegment(value: true, label: Text('YouTube Music')),
                ],
                selected: {_music},
                onSelectionChanged: _importing != null
                    ? null
                    : (s) => _switch(s.single),
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          problem,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                      if (!_found.containsKey(_music))
                        TextButton(
                          onPressed: _look,
                          child: const Text('Try again'),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Expanded(child: _importing == null ? _results() : _progress()),
              if (_log.isNotEmpty && (busy || _problem != null || _showLog))
                ToolLog(_log),
            ],
          ),
        ),
        actions: [
          if (!busy && _problem == null && _log.isNotEmpty)
            TextButton(
              onPressed: () => setState(() => _showLog = !_showLog),
              child: Text(_showLog ? 'Hide log' : 'Show log'),
            ),
          if (_importing != null && job.running)
            TextButton(onPressed: job.cancel, child: const Text('Stop')),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_importing != null ? 'Hide' : 'Close'),
          ),
        ],
      ),
    );
  }
}

/// Shown for as long as there is a song and its possible replacement, so that
/// the user can listen to both before one of them is deleted.
class ReplacementBar extends StatefulWidget {
  const ReplacementBar({super.key});
  @override
  State<ReplacementBar> createState() => _ReplacementBarState();
}

class _ReplacementBarState extends State<ReplacementBar> {
  bool _busy = false;

  Future<void> _do(Future<void> Function() what) async {
    setState(() => _busy = true);
    await what();
    if (mounted) setState(() => _busy = false);
  }

  Widget _listen(AppModel app, String label, Song song) {
    final player = app.controls;
    final current = player.current?.path == song.path;
    final playing = current && player.playing;
    return TextButton.icon(
      onPressed: _busy
          ? null
          : () => current ? player.toggle() : player.playNow(song),
      icon: Icon(
        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        size: 20,
      ),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.replacing, app.library, app.controls]),
      builder: (context, _) {
        final r = app.replacingSongs;
        if (r == null) return const SizedBox();
        final by = r.replacement;
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Material(
            color: Grays.raised,
            borderRadius: panelRadius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Replace "${r.original.title}" with '
                      '"${by.title}"${by.artist.isEmpty ? '' : ' by ${by.artist}'}?',
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _listen(app, 'New', by),
                        _listen(app, 'Original', r.original),
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Deletes the new song',
                          child: TextButton(
                            onPressed: _busy
                                ? null
                                : () => _do(app.discardReplacement),
                            child: const Text('Discard new'),
                          ),
                        ),
                        Tooltip(
                          message:
                              'Deletes the original. The new song takes its '
                              'place in your playlists.',
                          child: FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _do(app.keepReplacement),
                            child: const Text('Keep new, delete original'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
