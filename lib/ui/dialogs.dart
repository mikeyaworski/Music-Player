import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/files.dart';
import '../core/importer.dart';
import '../core/playlists.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'search_dialog.dart';
import 'theme.dart';

String count(int n) => n == 1 ? '1 song' : '$n songs';

String clock(int ms) {
  final s = ms ~/ 1000;
  final mm = s ~/ 60 % 60, ss = (s % 60).toString().padLeft(2, '0');
  return s >= 3600
      ? '${s ~/ 3600}:${mm.toString().padLeft(2, '0')}:$ss'
      : '$mm:$ss';
}

/// Asks for a valid playlist name, used for creating and renaming. A new one
/// can start out with a [suggestion].
Future<String?> askPlaylistName(
  BuildContext context, {
  Playlist? renaming,
  String suggestion = '',
}) {
  final store = AppScope.of(context).playlists;
  return showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: renaming == null ? 'New playlist' : 'Rename playlist',
      action: renaming == null ? 'Create' : 'Rename',
      initial: renaming?.name ?? suggestion,
      problem: (name) => store.nameProblem(name, renaming: renaming),
    ),
  );
}

/// The same for a folder of playlists.
Future<String?> askFolderName(BuildContext context, {String? renaming}) {
  final store = AppScope.of(context).playlists;
  return showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: renaming == null ? 'New folder' : 'Rename folder',
      action: renaming == null ? 'Create' : 'Rename',
      initial: renaming ?? '',
      problem: (name) => store.folderProblem(name, renaming: renaming),
    ),
  );
}

class _NameDialog extends StatefulWidget {
  final String title, action, initial;
  final String? Function(String name) problem;
  const _NameDialog({
    required this.title,
    required this.action,
    required this.initial,
    required this.problem,
  });
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _text.text.trim();
    final error = widget.problem(name);
    if (error != null) {
      setState(() => _error = error);
    } else {
      Navigator.pop(context, name);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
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
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}

/// Lets the user choose the folder for [p], or make one for it.
Future<void> moveToFolder(BuildContext context, Playlist p) async {
  final app = AppScope.of(context);
  Widget option(BuildContext context, IconData icon, String label, String? to) {
    final here = to == p.folder;
    return ListTile(
      leading: Icon(icon),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: here ? const Icon(Icons.check_rounded) : null,
      selected: here,
      onTap: () async {
        final folder = to ?? await askFolderName(context);
        if (folder != null && context.mounted) Navigator.pop(context, folder);
      },
    );
  }

  final folder = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Move "${p.name}" to'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 340,
        child: ListView(
          shrinkWrap: true,
          children: [
            option(
              context,
              Icons.create_new_folder_outlined,
              'New folder',
              null,
            ),
            option(context, Icons.folder_off_outlined, 'No folder', ''),
            for (final f in app.playlists.folders)
              option(context, Icons.folder_outlined, f, f),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  if (folder == null) return;
  // It may have been moved or deleted on another device meanwhile.
  final now = app.playlists.named(p.name);
  if (now == null) return;
  if (app.tryEdit(() => app.playlists.moveToFolder(now, folder))) {
    app.setFolderOpen(folder, true);
  }
}

/// What can be done with [songs] anywhere they are shown.
List<PopupMenuEntry<VoidCallback>> songActions(
  BuildContext context,
  List<Song> songs,
) {
  final app = AppScope.of(context);
  return [
    PopupMenuItem(
      value: () => app.controls.playNext(songs),
      child: const Text('Play next'),
    ),
    PopupMenuItem(
      value: () => app.controls.addToQueue(songs),
      child: const Text('Add to queue'),
    ),
    PopupMenuItem(
      value: () => addToPlaylist(context, songs),
      child: const Text('Add to playlist…'),
    ),
    if (songs.length == 1)
      PopupMenuItem(
        value: () => editSong(context, songs.single),
        child: const Text('Edit details…'),
      ),
    if (songs.length == 1) ..._youtubeActions(context, songs.single),
  ];
}

/// What to look for to find [song] on YouTube.
String searchTextFor(Song song) {
  // A file without tags is called by its name, which can have the ID in it.
  final title = song.title.replaceFirst('[${youtubeIdOf(song.path)}]', '');
  return '$title ${song.artist}'.trim();
}

List<PopupMenuEntry<VoidCallback>> _youtubeActions(
  BuildContext context,
  Song song,
) {
  final app = AppScope.of(context), id = youtubeIdOf(song.path);
  return [
    if (id != null)
      PopupMenuItem(
        value: () => app.openLink(platform.youtubeVideo(id)),
        child: const Text('Open on YouTube'),
      ),
    PopupMenuItem(
      value: () => app.openLink(platform.youtubeSearch(searchTextFor(song))),
      child: const Text('Search for alternative'),
    ),
    if (platform.canImport)
      PopupMenuItem(
        value: () => replaceSong(context, song),
        child: const Text('Replace…'),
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

/// The menu of the song in the player. [onClear] is null while it plays.
Future<void> showPlayerMenu(
  BuildContext context,
  Offset at,
  Song song, {
  required VoidCallback? onClear,
}) => showActions(context, at, [
  ...songActions(context, [song]),
  if (platform.canShowFolders) showInFolderAction(context, song),
  if (onClear != null) ...[
    const PopupMenuDivider(),
    PopupMenuItem(value: onClear, child: const Text('Clear player')),
  ],
]);

/// Lets the user change the title, artist and album of [song].
Future<void> editSong(BuildContext context, Song song) =>
    showDialog<void>(context: context, builder: (_) => _EditDialog(song));

class _EditDialog extends StatefulWidget {
  final Song song;
  const _EditDialog(this.song);
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final Map<String, String> _before = {
    'title': widget.song.title,
    'artist': widget.song.artist,
    'album': widget.song.album,
  };
  late final Map<String, TextEditingController> _text = {
    for (final e in _before.entries)
      e.key: TextEditingController(text: e.value),
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final app = AppScope.of(context);
    final edits = {
      for (final MapEntry(key: field, value: c) in _text.entries)
        if (c.text.trim() != _before[field]) field: c.text.trim(),
    };
    setState(() => _saving = true);
    final error = await app.editTags(widget.song, edits);
    if (!mounted) return;
    if (error == null) return Navigator.pop(context);
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  Widget _field(String field, String label, {String? hint}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: _text[field],
      autofocus: field == 'title',
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
      onSubmitted: (_) => _save(),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit details'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // What is shown for a song without a title.
            _field('title', 'Title', hint: baseTitle(widget.song.path)),
            _field('artist', 'Artist'),
            _field('album', 'Album'),
            Text(
              _error ?? 'Saved in the file ${widget.song.path}',
              style: TextStyle(
                color: _error == null
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
    ],
  );
}

/// Lets the user tick the playlists that [songs] should be in.
Future<void> addToPlaylist(BuildContext context, List<Song> songs) async {
  final app = AppScope.of(context);
  final changes = await showDialog<Map<String, bool>>(
    context: context,
    builder: (_) => _PlaylistsDialog(songs),
  );
  if (changes != null) app.changePlaylists(songs, changes);
}

class _PlaylistsDialog extends StatefulWidget {
  final List<Song> songs;
  const _PlaylistsDialog(this.songs);
  @override
  State<_PlaylistsDialog> createState() => _PlaylistsDialogState();
}

class _PlaylistsDialogState extends State<_PlaylistsDialog> {
  /// What was ticked or unticked, by playlist name. Saved with Done.
  final Map<String, bool> _changes = {};
  final _filter = TextEditingController();
  final _scroll = ScrollController();

  /// The row that Enter acts on, while the keyboard stays with the search box.
  /// 0 is for a new playlist, and the ones that are shown come after it.
  int? _marked;
  final _markedKey = GlobalKey();

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final app = AppScope.of(context);
    // Whoever searched for one that isn't there probably wants to make it.
    final name = await askPlaylistName(
      context,
      suggestion: _filter.text.trim(),
    );
    if (name == null || !mounted) return;
    if (app.tryEdit(() => app.playlists.create(name))) {
      setState(() {
        _changes[name] = true;
        _filter.clear();
        _marked = null;
      });
    }
  }

  List<Playlist> _shown() {
    final search = PlaylistSearch(_filter.text);
    return [
      for (final p in AppScope.of(context).playlists.playlists)
        if (p.matches(search)) p,
    ];
  }

  void _searched() {
    setState(() {
      // The best guess, which is a new playlist if there is no such one. On a
      // phone, Enter only puts the keyboard away.
      _marked = _filter.text.trim().isEmpty || platform.isPhone
          ? null
          : _shown().isEmpty
          ? 0
          : 1;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _mark(int row) {
    setState(() => _marked = row);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _markedKey.currentContext;
      if (row == null || !row.mounted) return;
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ]) {
        Scrollable.ensureVisible(row, alignmentPolicy: policy);
      }
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final keys = HardwareKeyboard.instance;
    if (e is KeyUpEvent ||
        _filter.value.isComposingRangeValid || // They choose a character then.
        keys.isShiftPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final shown = _shown(), marked = _marked?.clamp(0, shown.length);
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _mark(marked == null ? 0 : (marked + 1).clamp(0, shown.length));
      case LogicalKeyboardKey.arrowUp:
        if (marked != null && marked > 0) _mark(marked - 1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        // Holding it down doesn't tick and untick.
        if (e is! KeyDownEvent || marked == null) break;
        marked == 0 ? _create() : _toggle(shown[marked - 1]);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Null, a dash, stands for some of the songs but not all.
  bool? _before(Playlist p) {
    final here = PlaylistStore.countIn(p, widget.songs);
    return here == widget.songs.length
        ? true
        : here == 0
        ? false
        : null;
  }

  bool? _now(Playlist p) =>
      _changes.containsKey(p.name) ? _changes[p.name] : _before(p);

  void _set(Playlist p, bool? on) => setState(() {
    if (on == _before(p)) {
      _changes.remove(p.name);
    } else {
      _changes[p.name] = on!;
    }
  });

  /// Goes through the same states as a click on the checkbox.
  void _toggle(Playlist p) => _set(p, switch (_now(p)) {
    false => true,
    true => _before(p) == null ? null : false,
    null => false,
  });

  Widget _tile(Playlist p, {required bool marked}) {
    final songs = widget.songs, before = _before(p);
    return CheckboxListTile(
      key: marked ? _markedKey : null,
      tileColor: marked ? Grays.selected : null,
      controlAffinity: ListTileControlAffinity.leading,
      tristate: before == null,
      value: _now(p),
      title: Text(p.name),
      subtitle: Text(
        [
          before == null
              ? 'Has ${PlaylistStore.countIn(p, songs)} of these ${songs.length} songs'
              : count(p.entries.length),
          if (p.folder.isNotEmpty) p.folder,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onChanged: (on) => _set(p, on),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlists = AppScope.of(context).playlists;
    return AlertDialog(
      title: const Text('Add to playlist'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 340,
        child: ListenableBuilder(
          listenable: playlists,
          builder: (_, _) {
            final search = PlaylistSearch(_filter.text);
            final all = playlists.playlists;
            final shown = _shown(), marked = _marked?.clamp(0, shown.length);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _onKey,
                    child: FilterField(
                      controller: _filter,
                      hint: 'Search playlists',
                      // On a phone the keyboard would cover the list.
                      autofocus: !platform.isPhone,
                      onChanged: _searched,
                    ),
                  ),
                ),
                Flexible(
                  // As high as for all of them, so that the dialog doesn't
                  // change size with every letter.
                  child: SizedBox(
                    height: 56 + 72.0 * all.length.clamp(1, 6),
                    // A click on a row leaves the keyboard with the search.
                    child: TextFieldTapRegion(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: Column(
                          children: [
                            ListTile(
                              key: marked == 0 ? _markedKey : null,
                              tileColor: marked == 0 ? Grays.selected : null,
                              leading: const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Icon(Icons.add_rounded),
                              ),
                              title: const Text('New playlist'),
                              onTap: _create,
                            ),
                            for (final (i, p) in shown.indexed)
                              _tile(p, marked: marked == i + 1),
                            if (shown.isEmpty && !search.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Text('No playlists match your search.'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _changes),
          child: const Text('Done'),
        ),
      ],
    );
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
  final minePaths = {for (final e in mine) composed(e.path)};
  final otherPaths = {for (final e in c.entries) composed(e.path)};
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

/// A rounded search box with a button to clear it.
class FilterField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final bool autofocus;

  /// Called for typing as well as for clearing.
  final VoidCallback onChanged;
  final VoidCallback? onSubmitted;
  const FilterField({
    super.key,
    required this.controller,
    this.focusNode,
    required this.hint,
    this.autofocus = false,
    required this.onChanged,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    // The usual 48 around an icon leaves little for the text on a phone.
    final height = 48 + Theme.of(context).visualDensity.baseSizeAdjustment.dy;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      onChanged: (_) => onChanged(),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: Grays.hover,
        contentPadding: EdgeInsets.fromLTRB(
          0,
          10,
          controller.text.isEmpty ? 12 : 0,
          10,
        ),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(24)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(24)),
          borderSide: BorderSide(color: Grays.faint),
        ),
        prefixIcon: const Padding(
          padding: EdgeInsets.only(left: 12, right: 4),
          child: Icon(Icons.search_rounded, size: 20, color: Grays.faint),
        ),
        prefixIconConstraints: BoxConstraints(minHeight: height),
        suffixIconConstraints: BoxConstraints(minHeight: height),
        hintText: hint,
        hintStyle: const TextStyle(color: Grays.faint),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                iconSize: 18,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints.tightFor(width: 40, height: height),
                style: const ButtonStyle(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    );
  }
}
