import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/playlists.dart';
import '../core/shortcuts.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'backup.dart';
import 'dialogs.dart';
import 'drag_item.dart';
import 'import_dialog.dart';
import 'later_page.dart';
import 'player_bar.dart';
import 'queue_page.dart';
import 'search_dialog.dart';
import 'settings.dart';
import 'song_list.dart';
import 'theme.dart';
import 'update.dart';
import 'welcome.dart';

enum _Tab { songs, playlists, queue, later }

/// A playlist, or the name of a folder, being dragged to another place in the
/// list.
class _ListDrag {
  final Object item;
  _ListDrag(this.item);
}

/// Where that would land: in a folder, or at the top if it is empty, in front
/// of what has the key [before], or at the end.
typedef _Landing = ({String folder, String? before});

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  _Tab _tab = _Tab.songs;
  String? _playlist; // Name of the open playlist.
  String? _renaming; // Name of the playlist being renamed in the list.
  bool _archive = false; // Whether the archive is open.

  _Landing? _dropAt; // Where what is dragged would land.

  /// What the list of playlists is filtered by. In the sidebar the field for
  /// it is only there while [_filtering].
  final _filter = TextEditingController();
  final _filterFocus = FocusNode();
  bool _filtering = false;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _list = SongListKeys();
  final _scroll = ScrollController(); // Of the pages without a song list.
  late final AppModel _keysFrom;

  // Sorting a big library on every rebuild would be wasteful.
  List<Song>? _sortedFrom;
  SortBy? _sortedBy;
  ColumnSort? _sortedColumn;
  List<Song> _sorted = const [];

  /// The columns that lists were sorted by with a click, by the name of the
  /// playlist, or null for all songs. This is only for looking and playing: it
  /// isn't kept, and doesn't change the playlist.
  final Map<String?, ColumnSort> _columns = {};

  void _sortColumn(String? list, ColumnSort? sort) => setState(
    () => sort == null ? _columns.remove(list) : _columns[list] = sort,
  );

  @override
  void initState() {
    super.initState();
    _keysFrom = AppScope.of(context)
      ..screenKeys = _onKey
      ..showSong = _showSong;
  }

  @override
  void dispose() {
    if (_keysFrom.screenKeys == _onKey) _keysFrom.screenKeys = noScreenKeys;
    if (_keysFrom.showSong == _showSong) _keysFrom.showSong = (_) {};
    _search.dispose();
    _searchFocus.dispose();
    _filter.dispose();
    _filterFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _hasSearch =>
      _tab == _Tab.songs || _tab == _Tab.playlists && _playlist != null;

  bool _onKey(
    Chord key,
    ShortcutAction? action, {
    required bool typing,
    required bool repeat,
  }) {
    // Dialogs and menus have their own keys.
    if (!mounted || !_route!.isCurrent || _renaming != null) return false;
    if (action == ShortcutAction.search) {
      if (_hasSearch) {
        _searchFocus.requestFocus();
      } else {
        _go(_Tab.songs); // The search field comes with it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _searchFocus.requestFocus();
        });
      }
      return true;
    }
    if (typing && action != ShortcutAction.addToPlaylist) {
      // These do nothing useful in a single line, so they are for the list.
      final lists = {
        LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, //
        LogicalKeyboardKey.pageUp, LogicalKeyboardKey.pageDown,
      };
      if (!key.plain || !lists.contains(key.key)) return false;
    }
    if (_hasSearch) {
      return _list.onKey?.call(key, action, repeat: repeat) ?? false;
    }
    return key.plain && _scrollBy(key.key);
  }

  bool _scrollBy(LogicalKeyboardKey key) {
    if (!_scroll.hasClients) return false;
    final p = _scroll.position, page = p.viewportDimension * 0.9;
    final double to;
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        to = p.pixels - 56;
      case LogicalKeyboardKey.arrowDown:
        to = p.pixels + 56;
      case LogicalKeyboardKey.pageUp:
        to = p.pixels - page;
      case LogicalKeyboardKey.pageDown:
        to = p.pixels + page;
      case LogicalKeyboardKey.home:
        to = 0;
      case LogicalKeyboardKey.end:
        to = p.maxScrollExtent;
      default:
        return false;
    }
    p.jumpTo(to.clamp(0, p.maxScrollExtent));
    return true;
  }

  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _go(_Tab tab, [String? playlist]) => setState(() {
    _tab = tab;
    _playlist = playlist;
    _archive = false;
    _search.clear();
  });

  void _goArchive() {
    _go(_Tab.playlists);
    _archive = true;
  }

  /// From [playlist] or the archive to the list that it is in.
  void _goBack(Playlist? playlist) => playlist != null && playlist.archived
      ? _goArchive()
      : _go(_Tab.playlists);

  void _showSong(Song song) {
    _go(_Tab.songs);
    WidgetsBinding.instance.addPostFrameCallback((_) => _list.show?.call(song));
  }

  /// Shows the songs that match, such as those of an artist.
  void _show(String query) {
    _go(_Tab.songs);
    _search.text = query;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Focus(
      autofocus: true,
      child: ListenableBuilder(
        listenable: Listenable.merge([app.library, app.playlists, app.sort]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, size) =>
              size.maxWidth >= 760 ? _wide(context) : _narrow(context),
        ),
      ),
    );
  }

  Widget _wide(BuildContext context) {
    final playlist = _open(context);
    Widget panel(Widget child) => Material(
      color: Grays.panel,
      borderRadius: panelRadius,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    SizedBox(width: 240, child: panel(_sidebar(context))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: panel(
                        Column(
                          children: [
                            _header(context, playlist),
                            Expanded(child: _content(context, playlist)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const ReplacementBar(),
              PlayerBar(wide: true, onSearch: _show),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _narrow(BuildContext context) {
    final playlist = _open(context);
    return PopScope(
      canPop: _tab == _Tab.songs,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        playlist != null || _archive ? _goBack(playlist) : _go(_Tab.songs);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _header(context, playlist, narrow: true),
              Expanded(child: _content(context, playlist, narrow: true)),
              const ReplacementBar(),
              PlayerBar(wide: false, onSearch: _show),
            ],
          ),
        ),
        bottomNavigationBar: Stack(
          fit: StackFit.passthrough,
          children: [
            NavigationBar(
              selectedIndex: _tab.index,
              onDestinationSelected: (i) => _go(_Tab.values[i]),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.music_note_rounded),
                  label: 'Songs',
                ),
                NavigationDestination(
                  icon: Icon(Icons.library_music_rounded),
                  label: 'Playlists',
                ),
                NavigationDestination(
                  icon: Icon(Icons.queue_music_rounded),
                  label: 'Queue',
                ),
                NavigationDestination(
                  icon: Icon(Icons.bookmark_add_rounded),
                  label: 'Download later',
                ),
              ],
            ),
            // The bar has no setting for the cursor. This lies on top of it and
            // lets clicks through.
            const Positioned.fill(
              child: MouseRegion(
                opaque: false,
                cursor: SystemMouseCursors.click,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Playlist? _open(BuildContext context) {
    final name = _playlist;
    if (_tab != _Tab.playlists || name == null) return null;
    return AppScope.of(context).playlists.named(name);
  }

  Widget _sidebar(BuildContext context) => ListView(
    padding: const EdgeInsets.all(8),
    children: [
      _SideItem(
        icon: Icons.music_note_rounded,
        label: 'Songs',
        selected: _tab == _Tab.songs,
        onTap: () => _go(_Tab.songs),
      ),
      _SideItem(
        icon: Icons.queue_music_rounded,
        label: 'Queue',
        selected: _tab == _Tab.queue,
        onTap: () => _go(_Tab.queue),
      ),
      _SideItem(
        icon: Icons.bookmark_add_rounded,
        label: 'Download later',
        selected: _tab == _Tab.later,
        onTap: () => _go(_Tab.later),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 20, 0, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Playlists',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: _filtering ? 'Close search' : 'Search playlists',
              onPressed: _toggleFilter,
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              icon: Icon(
                _filtering ? Icons.search_off_rounded : Icons.search_rounded,
              ),
            ),
            _newFolderButton(context, compact: true),
            IconButton(
              tooltip: 'New playlist',
              onPressed: () => _create(context),
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
      ),
      if (_filtering)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _toggleFilter,
            },
            child: _filterField(),
          ),
        ),
      ..._playlistTiles(context),
    ],
  );

  void _toggleFilter() {
    setState(() {
      _filtering = !_filtering;
      _filter.clear();
    });
    if (!_filtering) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _filterFocus.requestFocus();
    });
  }

  Widget _filterField() => FilterField(
    controller: _filter,
    focusNode: _filterFocus,
    hint: 'Search playlists',
    onChanged: () => setState(() {}),
    onSubmitted: () {
      final search = PlaylistSearch(_filter.text);
      final first = _rows().whereType<Playlist>().firstOrNull;
      if (first != null && !search.isEmpty) _go(_Tab.playlists, first.name);
    },
  );

  /// What the list shows: names of folders, and playlists. Everything that
  /// matches a search is shown, also from closed folders.
  List<Object> _rows() {
    final search = PlaylistSearch(_filter.text);
    return [
      for (final item in _app.playlists.top)
        if (item is Playlist) ...[
          if (item.matches(search)) item,
        ] else if ([
              for (final p in _app.playlists.inFolder('$item'))
                if (p.matches(search)) p,
            ]
            case final inside
            when search.isEmpty ||
                inside.isNotEmpty ||
                search.matches('$item')) ...[
          item,
          if (_isOpen('$item')) ...inside,
        ],
    ];
  }

  /// Without seeing all of them, it isn't clear where one would land.
  bool get _movable => _filter.text.trim().isEmpty;

  bool _isOpen(String folder) =>
      _filter.text.trim().isNotEmpty || !_app.closedFolders.contains(folder);

  Widget _newFolderButton(BuildContext context, {bool compact = false}) =>
      IconButton(
        tooltip: 'New folder',
        onPressed: () => _createFolder(context),
        visualDensity: compact ? VisualDensity.compact : null,
        iconSize: compact ? 20 : null,
        icon: const Icon(Icons.create_new_folder_outlined),
      );

  List<Widget> _playlistTiles(BuildContext context) {
    final rows = _rows();
    return [
      ..._conflictTiles(context),
      for (final row in rows)
        row is Playlist
            ? _playlistTile(context, row)
            : _folderTile(context, row as String),
      if (rows.isNotEmpty) _endOfList(),
      ..._listEnd(context, rows.isEmpty),
    ];
  }

  /// What follows the playlists.
  List<Widget> _listEnd(BuildContext context, bool empty) {
    final archived = _app.playlists.archived;
    final open = _archive || (_open(context)?.archived ?? false);
    return [
      if (empty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _filter.text.trim().isNotEmpty
                ? 'No playlists match your search.'
                : archived.isEmpty
                ? 'No playlists yet.'
                : 'All playlists are in the archive.',
          ),
        ),
      if (archived.isNotEmpty || open)
        Padding(
          padding: EdgeInsets.only(top: platform.isPhone ? 8 : 0),
          child: _SideItem(
            icon: Icons.archive_outlined,
            label: 'Archive',
            selected: open,
            onTap: _goArchive,
            trailing: Text(
              '${archived.length}',
              style: const TextStyle(color: Grays.faint),
            ),
          ),
        ),
    ];
  }

  /// The list of playlists on a phone, where a handle at the side moves them.
  Widget _phonePlaylists(BuildContext context) {
    final rows = _rows();
    return ReorderableListView.builder(
      padding: const EdgeInsets.all(8),
      buildDefaultDragHandles: false,
      header: Column(children: _conflictTiles(context)),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _listEnd(context, rows.isEmpty),
      ),
      itemCount: rows.length,
      itemBuilder: (_, i) {
        final row = rows[i];
        if (row is! Playlist) {
          return KeyedSubtree(
            key: ValueKey('folder $row'),
            child: _folderItem(
              context,
              row as String,
              handle: _movable ? _handle(i) : null,
            ),
          );
        }
        return KeyedSubtree(
          key: ValueKey(row.name),
          child: row.name == _renaming
              ? _renameField(row)
              : _sideItem(context, row, trailing: _movable ? _handle(i) : null),
        );
      },
      onReorderItem: (from, to) {
        final others = [...rows]..removeAt(from);
        final next = to < others.length ? others[to] : null;
        final above = to > 0 ? others[to - 1] : null;
        _land(rows[from], switch ((rows[from], next, above)) {
          // A folder can't be in another one, so it goes below that.
          (final String _, _, _) => (
            folder: '',
            before: others
                .skip(to)
                .where((o) => o is! Playlist || o.folder.isEmpty)
                .map(PlaylistStore.keyOf)
                .firstOrNull,
          ),
          (_, final Playlist p, _) => (folder: p.folder, before: p.name),
          // At the end of a folder, or right below the name of an empty one.
          (_, _, Playlist(:final folder)) when folder.isNotEmpty => (
            folder: folder,
            before: null,
          ),
          (_, _, final String name) when _isOpen(name) => (
            folder: name,
            before: null,
          ),
          _ => (
            folder: '',
            before: next == null ? null : PlaylistStore.keyOf(next),
          ),
        });
      },
    );
  }

  Widget _handle(int index) => DragHandle(
    index: index,
    child: const Padding(
      padding: EdgeInsets.all(10),
      child: Icon(
        Icons.drag_handle_rounded,
        size: 20,
        color: Grays.faint,
        semanticLabel: 'Move',
      ),
    ),
  );

  /// The archive, from where playlists can be brought back.
  Widget _archivePage(BuildContext context) {
    final lists = _app.playlists.archived;
    if (lists.isEmpty) {
      return const Center(child: Text('No playlists in the archive.'));
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      itemCount: lists.length,
      itemBuilder: (_, i) {
        final p = lists[i];
        return p.name == _renaming
            ? _renameField(p)
            : _sideItem(
                context,
                p,
                trailing: TextButton.icon(
                  onPressed: () => _app.unarchivePlaylist(p),
                  icon: const Icon(Icons.unarchive_outlined, size: 20),
                  label: const Text('Restore'),
                ),
              );
      },
    );
  }

  List<Widget> _conflictTiles(BuildContext context) => [
    for (final c in _app.playlists.conflicts)
      ListTile(
        dense: true,
        leading: Icon(
          Icons.warning_amber,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text('${c.name} has two versions'),
        subtitle: const Text('Choose what to keep'),
        onTap: () => resolveConflict(context, c),
      ),
  ];

  Widget _renameField(Playlist p) => _RenameField(
    key: ValueKey('rename ${p.name}'),
    playlist: p,
    onDone: (name) => _finishRename(p, name),
  );

  Widget _sideItem(
    BuildContext context,
    Playlist p, {
    bool highlighted = false,
    Widget? trailing,
  }) => _SideItem(
    label: p.name,
    detail: [
      count(p.entries.length),
      if (p.archived && p.folder.isNotEmpty) p.folder,
    ].join(' · '),
    indent: p.folder.isNotEmpty && !p.archived,
    selected: _tab == _Tab.playlists && p.name == _playlist,
    highlighted: highlighted,
    onTap: () => _go(_Tab.playlists, p.name),
    onMenu: (at) => _playlistContextMenu(context, p, at),
    trailing: trailing,
  );

  Widget _folderItem(
    BuildContext context,
    String folder, {
    bool highlighted = false,
    Widget? handle,
  }) {
    final open = _isOpen(folder);
    final n = _app.playlists.inFolder(folder).length;
    return _SideItem(
      icon: open ? Icons.folder_open_rounded : Icons.folder_rounded,
      label: folder,
      detail: n == 1 ? '1 playlist' : '$n playlists',
      selected: false,
      highlighted: highlighted,
      onTap: () => setState(
        () => _app.setFolderOpen(folder, _app.closedFolders.contains(folder)),
      ),
      onMenu: (at) => showActions(context, at, [
        PopupMenuItem(
          value: () => _create(context, folder),
          child: const Text('New playlist here…'),
        ),
        PopupMenuItem(
          value: () => _renameFolder(context, folder),
          child: const Text('Rename…'),
        ),
        PopupMenuItem(
          value: () => _app.tryEdit(
            () => _app.playlists.removeFolder(folder),
            n == 0 ? null : 'Folder removed. Its playlists are still here.',
          ),
          child: const Text('Remove folder'),
        ),
      ]),
      trailing: Row(
        children: [
          Icon(
            open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 20,
            color: Grays.faint,
            semanticLabel: open ? 'Close' : 'Open',
          ),
          ?handle,
        ],
      ),
    );
  }

  /// Moves [item], a playlist or the name of a folder.
  void _land(Object item, _Landing to) => _app.tryEdit(() {
    final store = _app.playlists;
    if (item is! Playlist) {
      store.moveFolder('$item', before: to.before);
    } else if (to.before == null && to.folder.isNotEmpty) {
      store.moveToFolder(item, to.folder);
    } else {
      store.movePlaylist(item.name, folder: to.folder, before: to.before);
    }
  });

  /// What comes after [item] at the same level, as a place to land.
  _Landing _after(Object item) {
    final folder = item is Playlist ? item.folder : '';
    final store = _app.playlists;
    final level = folder.isEmpty ? store.top : store.inFolder(folder);
    final next = level
        .map(PlaylistStore.keyOf)
        .skipWhile((k) => k != PlaylistStore.keyOf(item))
        .skip(1)
        .firstOrNull;
    return (folder: folder, before: next);
  }

  /// Takes what is dropped where [landing] says, which is null if it can't be
  /// there. Songs are only taken with [onSongs].
  Widget _dropTarget({
    required Key key,
    required _Landing? Function(BuildContext tile, Object item, Offset at)
    landing,
    bool Function(SongDrag)? takes,
    void Function(SongDrag)? onSongs,
    required Widget Function(bool songsOver) builder,
  }) => Builder(
    key: key,
    builder: (tile) => DragTarget<Object>(
      onWillAcceptWithDetails: (d) => switch (d.data) {
        final SongDrag songs => takes?.call(songs) ?? false,
        _ListDrag() => true,
        _ => false,
      },
      onMove: (d) {
        if (d.data case _ListDrag(:final item)) {
          final at = landing(tile, item, d.offset);
          if (at != _dropAt) setState(() => _dropAt = at);
        }
      },
      onLeave: (_) => setState(() => _dropAt = null),
      onAcceptWithDetails: (d) {
        setState(() => _dropAt = null);
        switch (d.data) {
          case final SongDrag songs:
            onSongs?.call(songs);
          case _ListDrag(:final item):
            final at = landing(tile, item, d.offset);
            if (at != null) _land(item, at);
        }
      },
      builder: (_, over, _) => builder(over.any((d) => d is SongDrag)),
    ),
  );

  /// Takes playlists dropped onto it, and at its edge what goes above it.
  Widget _folderTile(BuildContext context, String folder) {
    final _Landing above = (folder: '', before: PlaylistStore.keyOf(folder));
    final _Landing inside = (folder: folder, before: null);
    return _dropTarget(
      key: ValueKey('folder $folder'),
      landing: (tile, item, at) {
        final box = tile.findRenderObject()! as RenderBox;
        final y = box.globalToLocal(at).dy / box.size.height;
        if (item is! Playlist) {
          return !_movable
              ? null
              : y < 0.5
              ? above
              : _after(folder);
        }
        if (_movable && y < 0.3) return above;
        return item.folder == folder ? null : inside;
      },
      builder: (_) => DropLine(
        top: _dropAt == above,
        bottom: false,
        child: DragItem(
          data: _ListDrag(folder),
          label: folder,
          child: _folderItem(context, folder, highlighted: _dropAt == inside),
        ),
      ),
    );
  }

  /// Takes songs dropped onto it, and playlists and folders dropped above or
  /// below it.
  Widget _playlistTile(BuildContext context, Playlist p) {
    if (p.name == _renaming) return _renameField(p);
    final _Landing above = (folder: p.folder, before: p.name);
    final below = _after(p);
    return _dropTarget(
      key: ValueKey('playlist ${p.name}'),
      takes: (d) => d.songs.isNotEmpty && d.playlist != p.name,
      onSongs: (d) => _app.addToPlaylist(p, d.songs),
      landing: (tile, item, at) {
        if (!_movable) return null;
        // A folder can't be in another one, so it goes below that.
        if (item is! Playlist && p.folder.isNotEmpty) return _after(p.folder);
        return inLowerHalf(tile, at) ? below : above;
      },
      builder: (songsOver) => DropLine(
        top: _dropAt == above,
        bottom: p.folder.isNotEmpty && below.before == null && _dropAt == below,
        child: DragItem(
          data: _ListDrag(p),
          label: p.name,
          child: _sideItem(context, p, highlighted: songsOver),
        ),
      ),
    );
  }

  /// Some room below the last one, as there may be a folder above it.
  Widget _endOfList() {
    const _Landing end = (folder: '', before: null);
    return _dropTarget(
      key: const ValueKey('end of the list'),
      landing: (_, _, _) => _movable ? end : null,
      builder: (_) => DropLine(
        top: _dropAt == end,
        bottom: false,
        child: const SizedBox(height: 24, width: double.infinity),
      ),
    );
  }

  AppModel get _app => AppScope.of(context);

  Future<void> _playlistContextMenu(
    BuildContext context,
    Playlist p,
    Offset at,
  ) async {
    final screen = Overlay.of(context).context.size!;
    final songs = [for (final r in _rowsOf(_app, p)) ?r.song];
    final action = await showMenu<VoidCallback>(
      popUpAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      position: RelativeRect.fromLTRB(
        at.dx,
        at.dy,
        screen.width - at.dx,
        screen.height - at.dy,
      ),
      items: [
        PopupMenuItem(
          enabled: songs.isNotEmpty,
          value: () => _app.controls.playAll(songs),
          child: const Text('Play'),
        ),
        PopupMenuItem(
          enabled: songs.isNotEmpty,
          value: () => _app.controls.addToQueue(songs),
          child: const Text('Add to queue'),
        ),
        PopupMenuItem(
          value: () => setState(() => _renaming = p.name),
          child: const Text('Rename'),
        ),
        ..._placeActions(context, p),
        PopupMenuItem(
          value: () => _delete(context, p),
          child: const Text('Delete…'),
        ),
      ],
    );
    if (mounted) action?.call();
  }

  /// The parts of a playlist's menu about where it is kept.
  List<PopupMenuEntry<VoidCallback>> _placeActions(
    BuildContext context,
    Playlist p,
  ) => p.archived
      ? [
          PopupMenuItem(
            value: () => _app.unarchivePlaylist(p),
            child: const Text('Restore from archive'),
          ),
        ]
      : [
          PopupMenuItem(
            value: () => moveToFolder(context, p),
            child: const Text('Move to folder…'),
          ),
          PopupMenuItem(
            value: () {
              if (_app.archivePlaylist(p) && _playlist == p.name) {
                _go(_Tab.playlists);
              }
            },
            child: const Text('Archive'),
          ),
        ];

  /// Returns what's wrong with [name], or null once the rename is settled.
  String? _finishRename(Playlist p, String? name) {
    if (name != null && name != p.name) {
      final problem = _app.playlists.nameProblem(name, renaming: p);
      if (problem != null) return problem;
      if (_app.tryEdit(() => _app.playlists.rename(p, name)) &&
          _playlist == p.name) {
        _playlist = name;
      }
    }
    setState(() => _renaming = null);
    return null;
  }

  Future<void> _delete(BuildContext context, Playlist p) async {
    if (await confirmDelete(context, p) &&
        _app.tryEdit(() => _app.playlists.delete(p)) &&
        _playlist == p.name) {
      _goBack(p);
    }
  }

  Future<void> _create(BuildContext context, [String folder = '']) async {
    final app = AppScope.of(context);
    final name = await askPlaylistName(context);
    if (name != null &&
        app.tryEdit(() => app.playlists.create(name, const [], folder))) {
      _filter.clear(); // It might not match.
      app.setFolderOpen(folder, true);
      _go(_Tab.playlists, name);
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final app = AppScope.of(context);
    final name = await askFolderName(context);
    if (name != null && app.tryEdit(() => app.playlists.createFolder(name))) {
      setState(_filter.clear);
    }
  }

  Future<void> _renameFolder(BuildContext context, String folder) async {
    final app = AppScope.of(context);
    final name = await askFolderName(context, renaming: folder);
    if (name == null || name == folder) return;
    final open = !app.closedFolders.contains(folder);
    if (app.tryEdit(() => app.playlists.renameFolder(folder, name))) {
      setState(() {
        app.setFolderOpen(folder, true);
        app.setFolderOpen(name, open);
      });
    }
  }

  Widget _header(
    BuildContext context,
    Playlist? playlist, {
    bool narrow = false,
  }) {
    final app = AppScope.of(context), library = app.library;
    final text = Theme.of(context).textTheme;
    final faint = text.bodyMedium!.copyWith(color: Grays.faint);

    // The songs that the big play and shuffle buttons act on.
    final songs = switch (_tab) {
      _Tab.songs => _filtered(app),
      _Tab.playlists => [
        if (playlist != null)
          for (final r in _rowsOf(app, playlist)) ?r.song,
      ],
      _Tab.queue || _Tab.later => const <Song>[],
    };
    final isList = _tab == _Tab.songs || playlist != null;
    final inside = playlist != null || _archive; // Of the list of playlists.
    final title = Text(
      switch (_tab) {
        _Tab.songs => 'Songs',
        _Tab.playlists =>
          playlist?.name ?? (_archive ? 'Archive' : 'Playlists'),
        _Tab.queue => 'Queue',
        _Tab.later => 'Download later',
      },
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: narrow ? text.headlineSmall : text.displaySmall,
    );
    final minutes =
        songs.fold(0, (sum, s) => sum + app.loudness.lengthOf(s)) ~/ 60000;
    final missing = (playlist?.entries.length ?? songs.length) - songs.length;
    final summary = [
      count(songs.length),
      if (minutes >= 60) '${minutes ~/ 60} hr ${minutes % 60} min',
      if (minutes > 0 && minutes < 60) '$minutes min',
      if (missing > 0) '$missing not on this device',
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            narrow && inside ? 4 : (narrow ? 20 : 24),
            narrow ? 8 : 20,
            12,
            0,
          ),
          child: Row(
            children: [
              if (narrow && inside)
                IconButton(
                  tooltip: 'Back',
                  onPressed: () => _goBack(playlist),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              Expanded(child: title),
              if (_tab == _Tab.playlists && !inside) ...[
                if (narrow) _newFolderButton(context),
                IconButton(
                  tooltip: 'New playlist',
                  onPressed: () => _create(context),
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
              if (app.updater case final updater?)
                UpdateButton(updater, narrow: narrow),
              if (platform.canImport) ...[
                IconButton(
                  tooltip: 'Search for a song to import',
                  iconSize: 22,
                  onPressed: () => searchAndImport(context),
                  icon: const Icon(Icons.travel_explore_rounded),
                ),
                _importButton(context, app),
              ],
              _libraryMenu(context, app),
            ],
          ),
        ),
        if (isList) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(narrow ? 20 : 24, 2, 20, 0),
            child: Text(summary, style: faint),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(narrow ? 20 : 24, 14, 12, 12),
            child: Row(
              children: [
                RoundPlayButton(
                  size: narrow ? 44 : 48,
                  tooltip: 'Play all',
                  onPressed: songs.isEmpty
                      ? null
                      : () => app.controls.playAll(songs),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Shuffle all',
                  iconSize: 26,
                  onPressed: songs.isEmpty
                      ? null
                      : () => app.controls.shuffleAll(songs),
                  icon: const Icon(Icons.shuffle_rounded),
                ),
                if (playlist != null)
                  _playlistMenu(context, app, playlist, songs),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: _searchField(playlist),
                    ),
                  ),
                ),
                if (playlist != null)
                  _columnMenu(playlist)
                else if (_tab == _Tab.songs)
                  _sortMenu(app),
              ],
            ),
          ),
        ] else if (narrow && _tab == _Tab.playlists && !inside)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: _filterField(),
          )
        else
          const SizedBox(height: 8),
        if (library.scanning)
          LinearProgressIndicator(
            minHeight: 2,
            backgroundColor: Colors.transparent,
            value: library.total == 0 ? null : library.scanned / library.total,
          ),
      ],
    );
  }

  Widget _importButton(BuildContext context, AppModel app) => ListenableBuilder(
    listenable: app.importer,
    builder: (_, _) => IconButton(
      tooltip: app.importer.running
          ? 'Importing…'
          : 'Import from YouTube or Spotify',
      iconSize: 22,
      onPressed: () => showImport(context),
      icon: app.importer.running
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                value: app.importer.total == 0 ? null : app.importer.progress,
              ),
            )
          : const Icon(Icons.download_rounded),
    ),
  );

  Widget _sortMenu(AppModel app) => PopupMenuButton<SortBy>(
    popUpAnimationStyle: AnimationStyle.noAnimation,
    tooltip: 'Sort',
    icon: const Icon(Icons.sort_rounded),
    onSelected: (by) {
      _sortColumn(null, null);
      app.setSort(by);
    },
    itemBuilder: (_) => [
      for (final (by, label) in const [
        (SortBy.title, 'Title'),
        (SortBy.artist, 'Artist'),
        (SortBy.album, 'Album'),
        (SortBy.newest, 'Newest files first'),
      ])
        CheckedPopupMenuItem(
          value: by,
          checked: by == app.sort.value && _columns[null] == null,
          child: Text(label),
        ),
    ],
  );

  /// The same as a click on a column's title, which narrow lists don't have.
  Widget _columnMenu(Playlist playlist) {
    final sort = _columns[playlist.name];
    return PopupMenuButton<VoidCallback>(
      popUpAnimationStyle: AnimationStyle.noAnimation,
      tooltip: 'Sort',
      icon: const Icon(Icons.sort_rounded),
      onSelected: (choose) => choose(),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: () => _sortColumn(playlist.name, null),
          checked: sort == null,
          child: const Text('Playlist order'),
        ),
        for (final column in SongColumn.values)
          CheckedPopupMenuItem(
            value: () => _sortColumn(
              playlist.name,
              sort?.by == column
                  ? (by: column, down: !sort!.down)
                  : nextSort(null, column),
            ),
            checked: sort?.by == column,
            child: Row(
              children: [
                Expanded(child: Text(column.label)),
                if (sort?.by == column)
                  Icon(
                    sort!.down
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    size: 18,
                    semanticLabel: sort.down ? 'descending' : 'ascending',
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// All rows of a playlist, in the order they are shown.
  List<SongRow> _rowsOf(AppModel app, Playlist playlist) {
    final rows = <SongRow>[], copies = <String, int>{};
    for (final (i, e) in playlist.entries.indexed) {
      final song = app.library.find(e.path);
      final copy = copies.update(
        song?.path ?? e.path,
        (n) => n + 1,
        ifAbsent: () => 0,
      );
      rows.add(
        song == null
            ? SongRow.missing(e, i, copy: copy)
            : SongRow(song, i, copy: copy, added: e.added),
      );
    }
    final sort = _columns[playlist.name];
    if (sort == null) return rows;
    return sortByColumn(
      rows,
      sort,
      song: (r) => r.song,
      title: (r) => r.title,
      length: app.loudness.lengthOf,
      added: (r) => r.added,
    );
  }

  Widget _libraryMenu(BuildContext context, AppModel app) =>
      PopupMenuButton<VoidCallback>(
        popUpAnimationStyle: AnimationStyle.noAnimation,
        tooltip: 'Library and settings',
        icon: const Icon(Icons.settings_rounded, size: 22),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: app.refresh,
            child: const Text('Refresh library'),
          ),
          PopupMenuItem(
            value: () => app.refresh(force: true),
            child: const Text('Force refresh (reread every file)'),
          ),
          const PopupMenuDivider(height: 8),
          if (platform.canShowFolders)
            PopupMenuItem(
              value: app.openMusicFolder,
              child: const Text('Open music folder'),
            ),
          PopupMenuItem(
            value: () => chooseMusicFolder(context),
            child: const Text('Change music folder…'),
          ),
          const PopupMenuDivider(height: 8),
          PopupMenuItem(
            value: () => exportBackup(context),
            child: const Text('Export playlists and settings…'),
          ),
          PopupMenuItem(
            value: () => importBackup(context),
            child: const Text('Import playlists and settings…'),
          ),
          const PopupMenuDivider(height: 8),
          PopupMenuItem(
            value: () => showSettings(context),
            child: const Text('Settings…'),
          ),
        ],
      );

  Widget _searchField(Playlist? playlist) => FilterField(
    controller: _search,
    focusNode: _searchFocus,
    // The longer ones don't fit on a small phone.
    hint: MediaQuery.sizeOf(context).width < 380
        ? 'Search'
        : playlist == null
        ? 'Search songs'
        : 'Search playlist',
    onChanged: () => setState(() {}),
  );

  Widget _playlistMenu(
    BuildContext context,
    AppModel app,
    Playlist p,
    List<Song> songs,
  ) => PopupMenuButton<VoidCallback>(
    popUpAnimationStyle: AnimationStyle.noAnimation,
    tooltip: 'Playlist options',
    icon: const Icon(Icons.more_horiz_rounded),
    onSelected: (f) => f(),
    itemBuilder: (_) => [
      PopupMenuItem(
        enabled: songs.isNotEmpty,
        value: () => app.controls.addToQueue(songs),
        child: const Text('Add playlist to queue'),
      ),
      PopupMenuItem(
        value: () async {
          final name = await askPlaylistName(context, renaming: p);
          if (name != null &&
              name != p.name &&
              app.tryEdit(() => app.playlists.rename(p, name))) {
            _go(_Tab.playlists, name);
          }
        },
        child: const Text('Rename…'),
      ),
      ..._placeActions(context, p),
      PopupMenuItem(
        value: () => _delete(context, p),
        child: const Text('Delete…'),
      ),
    ],
  );

  List<Song> _filtered(AppModel app) {
    final all = app.library.songs, by = app.sort.value;
    final column = _columns[null];
    if (!identical(all, _sortedFrom) ||
        by != _sortedBy ||
        column != _sortedColumn) {
      _sorted = sortSongs(all, by);
      if (column != null) {
        _sorted = sortByColumn(
          _sorted,
          column,
          song: (s) => s,
          title: (s) => s.title,
          length: app.loudness.lengthOf,
        );
      }
      _sortedColumn = column;
      _sortedFrom = all;
      _sortedBy = by;
    }
    final search = SongSearch(_search.text);
    if (search.isEmpty) return _sorted;
    return [
      for (final s in _sorted)
        if (search.matches(s)) s,
    ];
  }

  Widget _content(
    BuildContext context,
    Playlist? playlist, {
    bool narrow = false,
  }) {
    final app = AppScope.of(context);
    switch (_tab) {
      case _Tab.queue:
        return QueuePage(_scroll);
      case _Tab.later:
        return LaterPage(_scroll);
      case _Tab.songs:
        final songs = _filtered(app);
        List<SongRow> rows(List<Song> songs) => [
          for (var i = 0; i < songs.length; i++) SongRow(songs[i], i),
        ];
        final shown = rows(songs);
        return SongList(
          key: const ValueKey('songs'),
          keys: _list,
          onSearch: _show,
          rows: shown,
          all: identical(songs, _sorted) ? shown : rows(_sorted),
          sort: _columns[null],
          onSort: (sort) => _sortColumn(null, sort),
          empty: Text(
            _search.text.isNotEmpty
                ? 'No songs match your search.'
                : app.library.scanning
                ? 'Reading your music folder…'
                : 'No songs found in ${app.library.root}',
          ),
        );
      case _Tab.playlists:
        if (playlist == null) {
          if (_archive) return _archivePage(context);
          return narrow
              ? platform.isPhone
                    ? _phonePlaylists(context)
                    : ListView(
                        padding: const EdgeInsets.all(8),
                        children: _playlistTiles(context),
                      )
              : const Center(child: Text('Choose a playlist.'));
        }
        final search = SongSearch(_search.text);
        final all = _rowsOf(app, playlist);
        final rows = [
          for (final r in all)
            if (switch (r.song) {
              final song? => search.matches(song),
              null => search.matchesLabel(
                '${playlist.entries[r.index].label} '
                '${playlist.entries[r.index].path}',
              ),
            })
              r,
        ];
        final sort = _columns[playlist.name];
        return SongList(
          key: ValueKey('playlist ${playlist.name}'),
          keys: _list,
          onSearch: _show,
          rows: rows,
          all: all,
          playlist: playlist,
          reorderable: search.isEmpty && sort == null,
          sort: sort,
          onSort: (sort) => _sortColumn(playlist.name, sort),
          empty: Text(
            search.isEmpty
                ? 'Nothing here yet. Use a song\'s menu to add it.'
                : 'No songs match your search.',
          ),
        );
    }
  }
}

class _SideItem extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? detail;
  final bool selected, highlighted;

  /// Whether it is shown as being in the folder above it.
  final bool indent;
  final VoidCallback onTap;
  final void Function(Offset)? onMenu;
  final Widget? trailing;
  const _SideItem({
    this.icon,
    required this.label,
    this.detail,
    required this.selected,
    required this.onTap,
    this.highlighted = false,
    this.indent = false,
    this.onMenu,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : Grays.faint;
    final text = Theme.of(context).textTheme;
    return Semantics(
      selected: selected,
      child: Padding(
        // Keeps it apart from the ones above and below when both have a color.
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: selected ? Grays.raised : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: highlighted
                ? BorderSide(
                    color: Theme.of(context).colorScheme.primary,
                    width: 2,
                  )
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            onTap: onTap,
            onSecondaryTapUp: onMenu == null
                ? null
                : (d) => onMenu!(d.globalPosition),
            child: Row(
              children: [
                // Holding opens the menu, but not at the side with the buttons.
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPress: onMenu == null
                        ? null
                        : () {
                            Feedback.forLongPress(context);
                            final box =
                                context.findRenderObject()! as RenderBox;
                            onMenu!(
                              box.localToGlobal(box.size.center(Offset.zero)),
                            );
                          },
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        indent ? 48 : 12,
                        9,
                        trailing == null ? 12 : 8,
                        9,
                      ),
                      child: Row(
                        children: [
                          if (icon != null) ...[
                            Icon(icon, size: 22, color: color),
                            const SizedBox(width: 14),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodyLarge!.copyWith(
                                    color: icon == null ? Grays.text : color,
                                    fontWeight: icon == null
                                        ? null
                                        : FontWeight.w600,
                                  ),
                                ),
                                if (detail != null)
                                  Text(
                                    detail!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodyMedium!.copyWith(
                                      color: Grays.faint,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: trailing,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Edits a playlist's name right where it is listed. Enter or clicking away
/// saves, Escape cancels.
class _RenameField extends StatefulWidget {
  final Playlist playlist;

  /// Gets null when cancelled; returns a problem with the name, if any.
  final String? Function(String? name) onDone;
  const _RenameField({super.key, required this.playlist, required this.onDone});

  @override
  State<_RenameField> createState() => _RenameFieldState();
}

class _RenameFieldState extends State<_RenameField> {
  late final _text = TextEditingController(text: widget.playlist.name)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.playlist.name.length,
    );
  final _focus = FocusNode();
  String? _error;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish(cancelIfInvalid: true);
    });
    // Autofocus would give way to whatever was focused before the menu opened.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _finish({bool cancelIfInvalid = false}) {
    if (_finished || !mounted) return;
    final problem = widget.onDone(_text.text.trim());
    if (problem == null) {
      _finished = true;
    } else if (cancelIfInvalid) {
      _cancel();
    } else {
      setState(() => _error = problem);
      _focus.requestFocus();
    }
  }

  void _cancel() {
    _finished = true;
    widget.onDone(null);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
      child: TextField(
        controller: _text,
        focusNode: _focus,
        onEditingComplete: _finish,
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: Grays.hover,
          errorText: _error,
          errorMaxLines: 2,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 11,
            vertical: 12,
          ),
          border: const OutlineInputBorder(),
        ),
      ),
    ),
  );
}
