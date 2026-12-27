import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../platform.dart' as platform;

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose your music folder',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const Text(
                'All songs in it and its subfolders are added. Your '
                'playlists are kept there too, in a folder named '
                '"Playlists", so they sync along with your music.',
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => chooseMusicFolder(context),
                child: const Text('Choose folder'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> chooseMusicFolder(BuildContext context) async {
  final app = AppScope.of(context);
  final String? folder;
  if (Platform.isAndroid) {
    if (!await platform.hasStorageAccess()) {
      if (!context.mounted) return;
      final granted = await showDialog<bool>(
        context: context,
        builder: (_) => const _AccessDialog(),
      );
      if (granted != true) return;
    }
    if (!context.mounted) return;
    folder = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const FolderBrowser()));
  } else {
    folder = await platform.pickFolderWithSystemDialog();
  }
  if (folder != null) app.chooseRoot(folder);
}

/// Sends the user to Android's permission screen and notices when they return.
class _AccessDialog extends StatefulWidget {
  const _AccessDialog();
  @override
  State<_AccessDialog> createState() => _AccessDialogState();
}

class _AccessDialogState extends State<_AccessDialog>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state != AppLifecycleState.resumed) return;
    if (await platform.hasStorageAccess() && mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Allow access to files'),
    content: const Text(
      'Android needs your permission before the app can read your music '
      'and save playlists next to it. Turn on access on the next screen, '
      'then come back.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: platform.requestStorageAccess,
        child: const Text('Continue'),
      ),
    ],
  );
}

/// A minimal folder picker for Android.
class FolderBrowser extends StatefulWidget {
  const FolderBrowser({super.key});
  @override
  State<FolderBrowser> createState() => _FolderBrowserState();
}

class _FolderBrowserState extends State<FolderBrowser> {
  List<String> _roots = const [];
  String? _root, _folder;
  List<String> _children = const [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    platform.storageRoots().then((roots) {
      if (!mounted) return;
      _roots = roots;
      if (roots.length == 1) {
        _root = roots.first;
        _open(roots.first);
      } else {
        setState(() => _children = roots);
      }
    });
  }

  void _open(String folder) {
    var failed = false;
    var children = <String>[];
    try {
      children =
          [
            for (final d in Directory(folder).listSync().whereType<Directory>())
              if (!_name(d.path).startsWith('.')) d.path,
          ]..sort(
            (a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()),
          );
    } on FileSystemException {
      failed = true;
    }
    setState(() {
      _folder = folder;
      _children = children;
      _failed = failed;
    });
  }

  void _up() {
    if (_folder == _root) {
      setState(() {
        _folder = _root = null;
        _children = _roots;
        _failed = false;
      });
    } else {
      _open(Directory(_folder!).parent.path);
    }
  }

  String _name(String path) => _roots.contains(path)
      ? (path.startsWith('/storage/emulated')
            ? 'Internal storage'
            : 'SD card (${path.split('/').last})')
      : path.split('/').last;

  bool get _atTop =>
      _folder == null || (_folder == _root && _roots.length == 1);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _atTop,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _up();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(_folder == null ? 'Storage' : _name(_folder!)),
      ),
      body: _failed || _children.isEmpty
          ? Center(
              child: Text(
                _failed ? 'This folder can\'t be opened' : 'No folders in here',
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: _children.length,
              itemBuilder: (_, i) => ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(_name(_children[i])),
                onTap: () {
                  _root ??= _children[i];
                  _open(_children[i]);
                },
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _folder == null || _failed
                ? null
                : () => Navigator.pop(context, _folder),
            child: const Text('Use this folder'),
          ),
        ),
      ),
    ),
  );
}
