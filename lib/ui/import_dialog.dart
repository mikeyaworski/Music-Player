import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/importer.dart';
import '../core/song_list_file.dart';
import '../core/spotify.dart';
import '../core/spotify_account.dart';
import '../platform.dart' as platform;
import 'dialogs.dart';
import 'termux_setup.dart';
import 'theme.dart';
import 'tool_log.dart';

Future<void> showImport(BuildContext context) async {
  if (!await readyToImport(context) || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => const _ImportDialog(),
  );
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _link = TextEditingController();
  bool _makePlaylist = true, _wholePlaylist = false;

  /// The playlists in the CSV files that were chosen, and those of them that the
  /// user doesn't want.
  final List<SpotifyPlaylist> _files = [];
  final Set<SpotifyPlaylist> _unwanted = {};
  String? _fileProblem;

  List<SpotifyPlaylist> get _wanted => [
    for (final l in _files)
      if (!_unwanted.contains(l)) l,
  ];

  Future<void> _choose() async {
    String? problem;
    var found = const <SpotifyPlaylist>[];
    try {
      final file = await platform.pickSongList();
      if (file == null) return;
      found = readSongLists(
        file.uri.pathSegments.last,
        await file.readAsBytes(),
      );
    } on ImportProblem catch (e) {
      problem = e.message;
    } on FileSystemException catch (e) {
      problem = 'Couldn\'t open it: ${e.osError?.message ?? e.message}';
    } on PlatformException catch (e) {
      problem = 'Couldn\'t open it: ${e.message}';
    }
    if (!mounted) return;
    setState(() {
      _fileProblem = problem;
      _files.addAll(found);
    });
  }

  void _want(SpotifyPlaylist list, bool on) =>
      setState(() => on ? _unwanted.remove(list) : _unwanted.add(list));

  /// Lets the user choose a file, and which of the playlists in it to import.
  List<Widget> _fileRows() => [
    Padding(
      padding: rowPadding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              _files.isEmpty
                  ? 'Or a CSV file from Exportify or TuneMyMusic, which can be of '
                        'any length.'
                  : '${_wanted.length} of ${_files.length} '
                        '${_files.length == 1 ? 'playlist' : 'playlists'} from '
                        'files, with '
                        '${count(_wanted.fold(0, (n, l) => n + l.tracks.length))}',
            ),
          ),
          const SizedBox(width: 12),
          if (_files.isNotEmpty) ...[
            TextButton(
              onPressed: () => setState(() {
                _files.clear();
                _unwanted.clear();
              }),
              child: const Text('Clear'),
            ),
            const SizedBox(width: 8),
          ],
          FilledButton.tonal(
            onPressed: _choose,
            child: Text(_files.isEmpty ? 'Choose file…' : 'Add file…'),
          ),
        ],
      ),
    ),
    if (_fileProblem case final problem?)
      Padding(
        padding: rowPadding.copyWith(top: 8),
        child: Text(
          problem,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    if (_files.isNotEmpty) ...[
      const SizedBox(height: 8),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 200),
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final l in _files)
                CheckboxListTile(
                  // The box has room around it already. On the other side the
                  // scrollbar needs some.
                  contentPadding: const EdgeInsets.only(left: 4, right: 16),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    l.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  secondary: Text(count(l.tracks.length)),
                  value: !_unwanted.contains(l),
                  onChanged: (on) => _want(l, on!),
                ),
            ],
          ),
        ),
      ),
    ],
  ];

  /// Empty until the field holds nothing but usable links.
  List<ImportLink> get _targets {
    try {
      return ImportLink.all(_link.text);
    } on ImportProblem {
      return const [];
    }
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), job = app.importer;
    final text = Theme.of(context).textTheme;
    final targets = _targets;
    final both = targets.any((t) => t.video != null && t.playlist != null);
    final playlists =
        targets
            .where(
              (t) =>
                  t.spotify != null ||
                  t.playlist != null && (t.video == null || _wholePlaylist),
            )
            .length +
        _wanted.length;
    final spotify = targets.any((t) => t.spotify != null) || _wanted.isNotEmpty;
    final lookedUp = spotify || targets.any((t) => t.spotifyTrack != null);
    void start() => app.importFromYoutube(
      _link.text,
      files: _wanted,
      wholePlaylist: _wholePlaylist,
      makePlaylist: _makePlaylist,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([job, app.library]),
      builder: (context, _) => AlertDialog(
        scrollable: true, // For small windows.
        title: const Text('Import from YouTube or Spotify'),
        contentPadding: rowsDialogPadding,
        content: SizedBox(
          width: 624,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: job.running
                ? [
                    Padding(
                      padding: rowPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            job.status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 14),
                          LinearProgressIndicator(
                            value: job.total == 0 ? null : job.progress,
                            minHeight: 4,
                            borderRadius: BorderRadius.circular(2),
                            backgroundColor: Grays.raised,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            job.total == 0
                                ? ' '
                                : '${job.done} of ${job.total} done'
                                      '${job.alreadyHere > 0 ? ', ${job.alreadyHere} already in your library' : ''}'
                                      '${job.repeats > 0 ? ', ${job.repeats} listed more than once' : ''}',
                            style: text.bodyMedium!.copyWith(
                              color: Grays.faint,
                            ),
                          ),
                          ToolLog(job.log),
                        ],
                      ),
                    ),
                  ]
                : [
                    Padding(
                      padding: rowPadding,
                      child: TextField(
                        controller: _link,
                        autofocus: true,
                        minLines: 1,
                        maxLines: 6,
                        // Enter starts the import; pasted lines stay lines.
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: 'Links to videos, songs or playlists',
                          hintText: 'https://www.youtube.com/…',
                          helperText: targets.length > 1
                              ? '${targets.length} links'
                              : 'For several, put a space or a new line between them.',
                          errorText: job.problem,
                          errorMaxLines: 8,
                        ),
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => start(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ..._fileRows(),
                    const SizedBox(height: 8),
                    if (both)
                      SwitchListTile(
                        contentPadding: rowPadding,
                        title: Text(
                          targets.length == 1
                              ? 'Import the whole playlist'
                              : 'Import whole playlists',
                        ),
                        subtitle: const Text(
                          'Instead of just the video that the link is to.',
                        ),
                        value: _wholePlaylist,
                        onChanged: (v) => setState(() => _wholePlaylist = v),
                      ),
                    if (playlists > 0)
                      SwitchListTile(
                        contentPadding: rowPadding,
                        title: Text(
                          playlists == 1
                              ? 'Create a playlist too'
                              : 'Create $playlists playlists too',
                        ),
                        subtitle: const Text('With the same name and order.'),
                        value: _makePlaylist,
                        onChanged: (v) => setState(() => _makePlaylist = v),
                      ),
                    Padding(
                      padding: rowPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (spotify && app.spotify.connected ||
                              job.needsAccount)
                            const _SpotifyConnection(),
                          const SizedBox(height: 8),
                          Text(
                            'yt-dlp downloads songs as M4A into your music folder. '
                            'Songs you already have are skipped.'
                            '${lookedUp ? ' Songs from Spotify and files are looked up on YouTube.' : ''}',
                            style: text.bodyMedium!.copyWith(
                              color: Grays.faint,
                            ),
                          ),
                          if (job.notice case final notice?)
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Text(notice),
                            ),
                          if (app.imported case final songs
                              when songs.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Imported ${count(songs.length)}, counting '
                                      'the ones you already had.',
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  FilledButton.tonal(
                                    onPressed: () =>
                                        addToPlaylist(context, songs),
                                    child: const Text('Add to playlist…'),
                                  ),
                                ],
                              ),
                            ),
                          if (job.failures.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              '${count(job.failures.length)} couldn\'t be downloaded',
                              style: text.titleSmall,
                            ),
                            const SizedBox(height: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  [
                                    for (final f in job.failures)
                                      '${f.title}: ${f.reason}',
                                  ].join('\n'),
                                  style: text.bodyMedium!.copyWith(
                                    color: Grays.faint,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (job.log.isNotEmpty) ToolLog(job.log),
                          if (job.failures.isNotEmpty)
                            _KeepForLater(
                              job.failedSongs,
                              nameless:
                                  job.failures.length - job.failedSongs.length,
                            ),
                        ],
                      ),
                    ),
                  ],
          ),
        ),
        actions: [
          if (job.running)
            TextButton(onPressed: job.cancel, child: const Text('Stop')),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(job.running ? 'Hide' : 'Close'),
          ),
          if (!job.running)
            FilledButton(onPressed: start, child: const Text('Import')),
        ],
      ),
    );
  }
}

/// Offers to put the songs that failed on the list to download later.
class _KeepForLater extends StatelessWidget {
  final List<String> songs;

  /// How many more failed that can't be looked up.
  final int nameless;
  const _KeepForLater(this.songs, {required this.nameless});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final faint = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: Grays.faint);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (songs.isNotEmpty)
            ListenableBuilder(
              listenable: app.later,
              builder: (_, _) {
                final done = app.later.hasAll(songs);
                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        done
                            ? 'Added to your Download later list.'
                            : 'Add the ${songs.length == 1 ? 'failed song' : '${songs.length} failed songs'} '
                                  'to your Download later list?',
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (done)
                      const Icon(Icons.check_rounded, color: Grays.faint)
                    else
                      FilledButton.tonal(
                        onPressed: () =>
                            app.tryEdit(() => app.later.add(songs)),
                        child: const Text('Add'),
                      ),
                  ],
                );
              },
            ),
          if (nameless > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'YouTube gave no name for '
                '${nameless == 1 ? '1 video, so it' : '$nameless videos, so they'} '
                'can\'t be looked up.',
                style: faint,
              ),
            ),
        ],
      ),
    );
  }
}

/// Tells whether Spotify is connected, and what that is good for.
class _SpotifyConnection extends StatelessWidget {
  const _SpotifyConnection();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), account = app.spotify;
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                account.connected
                    ? 'Connected to Spotify.'
                    : 'With your own Spotify account, private playlists and those '
                          'with more than 100 songs can be imported too.',
              ),
            ),
            const SizedBox(width: 12),
            if (account.connected)
              TextButton(
                onPressed: () => app.tryEdit(account.disconnect),
                child: const Text('Disconnect'),
              )
            else
              FilledButton.tonal(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const _ConnectDialog(),
                ),
                child: const Text('Connect…'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog();
  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  late final AppModel _app = AppScope.of(context);
  late final SpotifyAccount _account = _app.spotify;
  late final _id = TextEditingController(text: _account.clientId);
  String? _problem;
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(const ClipboardData(text: SpotifyAccount.redirect));
    if (mounted) setState(() => _copied = true);
  }

  @override
  void dispose() {
    _account.cancel();
    _id.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() => _problem = null);
    String? problem;
    var done = false;
    try {
      done = await _account.connect(_id.text, _app.openLink);
    } on ImportProblem catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    if (done) return Navigator.pop(context);
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _account,
    builder: (context, _) => AlertDialog(
      scrollable: true,
      title: const Text('Connect Spotify'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _account.connecting
              ? const [
                  Text('Allow it on the page that opened in your browser.'),
                  SizedBox(height: 14),
                  LinearProgressIndicator(
                    minHeight: 4,
                    backgroundColor: Grays.raised,
                  ),
                ]
              : [
                  const Text(
                    'Spotify asks everybody to register an app of their own for '
                    'this, once. The account that registers it needs Premium.',
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '1. Create an app on Spotify\'s dashboard. The name and '
                    'description can be anything.\n'
                    '2. Add this as the redirect URI. Music Player uses any free '
                    'port, not just this one.',
                  ),
                  TextButton.icon(
                    onPressed: _copy,
                    icon: Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 18,
                    ),
                    label: Text(
                      '${SpotifyAccount.redirect}${_copied ? ' (copied)' : ''}',
                    ),
                  ),
                  const Text(
                    '3. Choose Web API, save, and copy the client ID.',
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => _app.openLink(SpotifyAccount.dashboard),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Open the dashboard'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _id,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Client ID',
                      errorText: _problem,
                      errorMaxLines: 5,
                    ),
                    onSubmitted: (_) => _connect(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Music Player can then read your playlists, but not change '
                    'anything.',
                    style: Theme.of(context).textTheme.bodyMedium!
                        .copyWith(color: Grays.faint),
                  ),
                ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              _account.connecting ? _account.cancel() : Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (!_account.connecting)
          FilledButton(onPressed: _connect, child: const Text('Connect')),
      ],
    ),
  );
}
