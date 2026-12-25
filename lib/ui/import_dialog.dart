import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/importer.dart';
import 'dialogs.dart';
import 'theme.dart';

Future<void> showImport(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _ImportDialog());

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _link = TextEditingController();
  bool _makePlaylist = true, _wholePlaylist = false;

  /// Null until the field holds a usable link.
  YoutubeLink? get _target {
    try {
      return YoutubeLink(_link.text);
    } on ImportProblem {
      return null;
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
    final target = _target;
    final both = target?.video != null && target?.playlist != null;
    final playlist =
        target?.playlist != null && (target?.video == null || _wholePlaylist);
    void start() => app.importFromYoutube(
      _link.text,
      wholePlaylist: _wholePlaylist,
      makePlaylist: _makePlaylist,
    );
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => AlertDialog(
        scrollable: true, // For small windows.
        title: const Text('Import from YouTube'),
        content: SizedBox(
          width: 600,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: job.running
                ? [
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
                      style: text.bodyMedium!.copyWith(color: Grays.faint),
                    ),
                    _Log(job.log),
                  ]
                : [
                    TextField(
                      controller: _link,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Video or playlist link',
                        hintText: 'https://www.youtube.com/…',
                        errorText: job.problem,
                        errorMaxLines: 4,
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => start(),
                    ),
                    const SizedBox(height: 12),
                    if (both)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Import the whole playlist'),
                        subtitle: const Text(
                          'This link is to one video in a playlist.',
                        ),
                        value: _wholePlaylist,
                        onChanged: (v) => setState(() => _wholePlaylist = v),
                      ),
                    if (playlist)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Create a playlist too'),
                        subtitle: const Text(
                          'With the same name and order as on YouTube.',
                        ),
                        value: _makePlaylist,
                        onChanged: (v) => setState(() => _makePlaylist = v),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'yt-dlp downloads songs as M4A into your music folder. '
                      'Songs you already have are skipped.',
                      style: text.bodyMedium!.copyWith(color: Grays.faint),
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
                    if (job.log.isNotEmpty) _Log(job.log),
                    if (job.failures.isNotEmpty)
                      _KeepForLater(
                        job.failedSongs,
                        nameless: job.failures.length - job.failedSongs.length,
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
                '${nameless == 1 ? '1 video is' : '$nameless videos are'} '
                'private or deleted, so there is no name to look up.',
                style: faint,
              ),
            ),
        ],
      ),
    );
  }
}

/// The output of yt-dlp. Follows the newest line until scrolled up.
class _Log extends StatelessWidget {
  final List<String> lines;
  const _Log(this.lines);

  @override
  Widget build(BuildContext context) => Container(
    height: 200,
    margin: const EdgeInsets.only(top: 16),
    decoration: BoxDecoration(
      color: Grays.window,
      borderRadius: BorderRadius.circular(8),
    ),
    child: SelectionArea(
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.all(12),
        itemCount: lines.length,
        itemBuilder: (_, i) => Text(
          lines[lines.length - 1 - i],
          style: const TextStyle(
            fontFamily: 'Consolas',
            fontSize: 12,
            height: 1.45,
            color: Grays.faint,
          ),
        ),
      ),
    ),
  );
}
