import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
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
  bool _makePlaylist = true;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), job = app.importer;
    final text = Theme.of(context).textTheme;
    void start() => app.importPlaylist(_link.text, _makePlaylist);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => AlertDialog(
        title: const Text('Import a YouTube playlist'),
        content: SizedBox(
          width: 460,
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
                                '${job.alreadyHere > 0 ? ', ${job.alreadyHere} already in your library' : ''}',
                      style: text.bodyMedium!.copyWith(color: Grays.faint),
                    ),
                  ]
                : [
                    TextField(
                      controller: _link,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Playlist link',
                        hintText: 'https://www.youtube.com/playlist?list=…',
                        errorText: job.problem,
                        errorMaxLines: 4,
                      ),
                      onSubmitted: (_) => start(),
                    ),
                    const SizedBox(height: 12),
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
                      'yt-dlp downloads the songs as M4A into your music '
                      'folder. Songs you already have are skipped.',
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
                            job.failures.join('\n'),
                            style: text.bodyMedium!.copyWith(
                              color: Grays.faint,
                            ),
                          ),
                        ),
                      ),
                    ],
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
