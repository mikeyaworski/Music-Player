import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/playlists.dart';
import '../core/song.dart';
import '../platform.dart' as platform;

String count(int n) => n == 1 ? '1 song' : '$n songs';

String clock(int ms) {
  final s = ms ~/ 1000;
  final mm = s ~/ 60 % 60, ss = (s % 60).toString().padLeft(2, '0');
  return s >= 3600
      ? '${s ~/ 3600}:${mm.toString().padLeft(2, '0')}:$ss'
      : '$mm:$ss';
}

/// Asks for a valid playlist name, used for creating and renaming.
Future<String?> askPlaylistName(BuildContext context, {Playlist? renaming}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(renaming: renaming),
    );

class _NameDialog extends StatefulWidget {
  final Playlist? renaming;
  const _NameDialog({this.renaming});
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.renaming?.name);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _text.text.trim();
    final error = AppScope.of(context).playlists
        .nameProblem(name, renaming: widget.renaming);
    if (error != null) {
      setState(() => _error = error);
    } else {
      Navigator.pop(context, name);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.renaming == null ? 'New playlist' : 'Rename playlist'),
    content: TextField(
      controller: _text,
      autofocus: true,
      decoration: InputDecoration(labelText: 'Name', errorText: _error),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.renaming == null ? 'Create' : 'Rename'),
      ),
    ],
  );
}

/// What can be done with [songs] anywhere they are shown.
List<PopupMenuEntry<VoidCallback>> songActions(
  BuildContext context,
  List<Song> songs,
) {
  final app = AppScope.of(context);
  final liked = songs.every(app.playlists.isLiked);
  return [
    PopupMenuItem(
      value: () => app.player.playNext(songs),
      child: const Text('Play next'),
    ),
    PopupMenuItem(
      value: () => app.player.addToQueue(songs),
      child: const Text('Add to queue'),
    ),
    PopupMenuItem(
      value: () => addToPlaylist(context, songs),
      child: const Text('Add to playlist…'),
    ),
    PopupMenuItem(
      value: () => app.tryEdit(
        () => app.playlists.setLiked(songs, !liked),
        liked ? 'Removed from Liked' : 'Added to Liked',
      ),
      child: Text(liked ? 'Remove from Liked' : 'Like'),
    ),
  ];
}

PopupMenuEntry<VoidCallback> showInFolderAction(
  BuildContext context,
  Song song,
) {
  final app = AppScope.of(context);
  return PopupMenuItem(
    value: () => app.showInFolder(song),
    child: const Text('Show in folder'),
  );
}

/// Opens a menu at [at] and does what is chosen. True if anything was.
Future<bool> showActions(
  BuildContext context,
  Offset at,
  List<PopupMenuEntry<VoidCallback>> items,
) async {
  final screen = Overlay.of(context).context.size!;
  final action = await showMenu<VoidCallback>(
    popUpAnimationStyle: AnimationStyle.noAnimation,
    context: context,
    position: RelativeRect.fromLTRB(
      at.dx,
      at.dy,
      screen.width - at.dx,
      screen.height - at.dy,
    ),
    items: items,
  );
  if (action == null || !context.mounted) return false;
  action();
  return true;
}

/// The menu of a single song outside of a list.
Future<void> showSongMenu(BuildContext context, Offset at, Song song) =>
    showActions(context, at, [
      ...songActions(context, [song]),
      if (platform.canShowFolders) showInFolderAction(context, song),
    ]);

Future<void> addToPlaylist(BuildContext context, List<Song> songs) async {
  final app = AppScope.of(context);
  final choice = await showDialog<Object>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Add to playlist'),
      children: [
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New playlist'),
          onTap: () => Navigator.pop(context, true),
        ),
        for (final p in app.playlists.playlists)
          ListTile(
            leading: const Icon(Icons.queue_music),
            title: Text(p.name),
            subtitle: Text(count(p.entries.length)),
            onTap: () => Navigator.pop(context, p),
          ),
      ],
    ),
  );
  if (choice is Playlist) {
    app.addToPlaylist(choice, songs);
  } else if (choice == true && context.mounted) {
    final name = await askPlaylistName(context);
    if (name != null) {
      app.tryEdit(
        () => app.playlists.create(name, songs),
        'Added ${count(songs.length)} to $name',
      );
    }
  }
}

Future<bool> confirmDelete(BuildContext context, Playlist p) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${p.name}"?'),
        content: const Text(
          'Its file is deleted here, and on your other devices once they '
          'sync. Your songs are not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;

/// Lets the user settle a playlist that was changed on two devices at once.
Future<void> resolveConflict(BuildContext context, PlaylistConflict c) async {
  final app = AppScope.of(context), store = app.playlists;
  final mine = store.named(c.name)?.entries ?? const <PlaylistEntry>[];
  final minePaths = {for (final e in mine) e.path};
  final otherPaths = {for (final e in c.entries) e.path};
  final choice = await showDialog<void Function(PlaylistConflict)>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Two versions of "${c.name}"'),
      content: Text(
        'It was changed on two devices before they synced.\n\n'
        'Current version: ${count(mine.length)}, '
        '${minePaths.difference(otherPaths).length} only here\n'
        'Other version: ${count(c.entries.length)}, '
        '${otherPaths.difference(minePaths).length} only there\n\n'
        'Merging keeps the current order and adds the missing songs at the '
        'end.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Later'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, store.resolveKeepCurrent),
          child: const Text('Keep current'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, store.resolveUseOther),
          child: const Text('Use other'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, store.resolveMerge),
          child: const Text('Merge'),
        ),
      ],
    ),
  );
  if (choice != null) app.tryEdit(() => choice(c));
}
