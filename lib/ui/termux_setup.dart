import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/importer.dart';
import '../termux.dart';
import 'theme.dart';

/// Whether songs can be imported. On Android, this first helps the user to set
/// Termux up if that wasn't done yet.
Future<bool> readyToImport(BuildContext context) async {
  final app = AppScope.of(context), termux = app.termux;
  if (termux == null) return true;
  if (app.termuxReady && await termux.access() == TermuxAccess.allowed) {
    return true;
  }
  return context.mounted && await showTermuxSetup(context, termux);
}

/// True if all is set up when the user closes it.
Future<bool> showTermuxSetup(BuildContext context, Termux termux) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _SetupDialog(termux),
    ) ??
    false;

class _SetupDialog extends StatefulWidget {
  final Termux termux;
  const _SetupDialog(this.termux);
  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog>
    with WidgetsBindingObserver {
  Termux get _termux => widget.termux;
  TermuxAccess? _access;
  bool _checking = false, _copied = false;
  String? _problem, _version;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _look();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Termux, the browser or Android's question.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _look();
  }

  /// Sees how far the user got.
  Future<void> _look() async {
    if (_checking) return;
    final access = await _termux.access();
    if (!mounted || _checking) return;
    setState(() {
      _access = access;
      _checking = access == TermuxAccess.allowed;
      _version = _problem = null;
    });
    if (!_checking) return;
    String? version, problem;
    try {
      version = await _termux.check();
    } on ImportProblem catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    if (version != null) AppScope.of(context).setTermuxReady();
    setState(() {
      _checking = false;
      _version = version;
      _problem = problem;
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(const ClipboardData(text: Termux.setup));
    if (mounted) setState(() => _copied = true);
  }

  Widget _step(
    int number,
    String text, {
    required bool done,
    List<Widget> buttons = const [],
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          child: done
              ? const Align(
                  alignment: Alignment.topLeft,
                  child: Icon(Icons.check_rounded, size: 20),
                )
              : Text('$number.'),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text),
              if (buttons.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, runSpacing: 4, children: buttons),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final installed = _access != null && _access != TermuxAccess.notInstalled;
    final allowed = _access == TermuxAccess.allowed, ready = _version != null;
    final faint = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: Grays.faint);
    return AlertDialog(
      scrollable: true,
      title: const Text('Set up importing'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Songs are downloaded by yt-dlp, which runs in Termux, a free '
              'app with a command line. This sets it up once.',
            ),
            _step(
              1,
              'Install Termux from F-Droid, not from Google Play.',
              done: installed,
              buttons: [
                if (!installed)
                  FilledButton.tonal(
                    onPressed: () =>
                        AppScope.of(context).openLink(Termux.website),
                    child: const Text('Get Termux'),
                  ),
              ],
            ),
            _step(
              2,
              'Let Music Player run commands in Termux.',
              done: allowed,
              buttons: [
                if (installed && !allowed)
                  FilledButton.tonal(
                    onPressed: _termux.requestAccess,
                    child: const Text('Allow'),
                  ),
              ],
            ),
            _step(
              3,
              'Copy the command, paste it in Termux and press Enter. It takes a '
              'few minutes. At the end, allow Termux to use your files.',
              done: ready,
              buttons: [
                if (!ready) ...[
                  FilledButton.tonal(
                    onPressed: _copy,
                    child: Text(_copied ? 'Copied' : 'Copy command'),
                  ),
                  if (installed)
                    FilledButton.tonal(
                      onPressed: _termux.open,
                      child: const Text('Open Termux'),
                    ),
                ],
              ],
            ),
            const SizedBox(height: 20),
            if (_checking) ...[
              Text('Checking…', style: faint),
              const SizedBox(height: 10),
              const LinearProgressIndicator(
                minHeight: 4,
                backgroundColor: Grays.raised,
              ),
            ] else if (_version case final version?)
              Text('All set, with yt-dlp $version.')
            else if (_problem case final problem?)
              Text(
                problem,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        if (!ready)
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Close'),
          ),
        if (ready)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          )
        else
          FilledButton(
            onPressed: _checking ? null : _look,
            child: const Text('Check'),
          ),
      ],
    );
  }
}
