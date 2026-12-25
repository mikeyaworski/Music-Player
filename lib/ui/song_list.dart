import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/playlists.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'dialogs.dart';
import 'drag_item.dart';
import 'like_button.dart';
import 'song_links.dart';
import 'theme.dart';

/// One row: a song, or a playlist line whose song isn't on this device.
class SongRow {
  final Song? song;
  final String title;

  /// Position in the playlist, which differs from the row while searching.
  final int index;

  /// Stays the same when the list is searched, sorted or changed.
  final String key;

  /// [copy] counts up if a playlist file has the same song several times.
  SongRow(Song this.song, this.index, [int copy = 0])
    : title = song.title,
      key = '$copy ${song.path}';
  SongRow.missing(PlaylistEntry e, this.index, [int copy = 0])
    : song = null,
      title = e.label.isNotEmpty ? e.label : baseTitle(e.path),
      key = '$copy ${e.path}';
}

/// Songs being dragged, and where from if that is a playlist.
class SongDrag {
  final List<Song> songs;
  final String? playlist;

  /// Positions in [playlist].
  final Set<int> indexes;
  SongDrag(this.songs, this.playlist, this.indexes);
}

class SongList extends StatefulWidget {
  final List<SongRow> rows;

  /// Also those that the search leaves out. They can still be selected.
  final List<SongRow> all;

  /// Set when showing a playlist, which adds "remove".
  final Playlist? playlist;
  final bool reorderable;
  final Widget empty;

  /// Called with a search when an artist or album is clicked.
  final void Function(String query) onSearch;
  const SongList({
    super.key,
    required this.rows,
    required this.all,
    required this.onSearch,
    required this.empty,
    this.playlist,
    this.reorderable = false,
  });

  @override
  State<SongList> createState() => _SongListState();
}

class _SongListState extends State<SongList> {
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'songs');
  final Set<String> _selected = {}; // Keys of rows.
  List<SongRow>? _chosenCache;

  /// The key of the row that a Shift-click selects from.
  String? _anchor;

  /// The row that a dragged song would land in front of.
  int? _dropAt;
  final _listKey = GlobalKey();
  double _extent = 46; // Height of a row.

  bool get _mouse => !platform.isPhone;

  /// On a phone, selecting is a mode of its own: taps tick songs until none
  /// are left or it is closed.
  bool get _picking => !_mouse && _selected.isNotEmpty;

  @override
  void didUpdateWidget(SongList old) {
    super.didUpdateWidget(old);
    _chosenCache = null;
    if (old.playlist?.name != widget.playlist?.name) _forget();
    // Songs that are gone would come back selected.
    if (_selected.isNotEmpty) {
      _selected.retainAll({for (final r in widget.all) r.key});
    }
  }

  /// The selected rows, in order, whether the search shows them or not.
  List<SongRow> get _chosen => _chosenCache ??= _selected.isEmpty
      ? const []
      : [
          for (final r in widget.all)
            if (_selected.contains(r.key)) r,
        ];

  void _change(VoidCallback change) => setState(() {
    change();
    _chosenCache = null;
  });

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(int i) => _change(() {
    final key = widget.rows[i].key;
    if (!_selected.remove(key)) _selected.add(key);
    _anchor = key;
  });

  void _forget() {
    _selected.clear();
    _anchor = null;
    _chosenCache = null;
  }

  void _clear() => _change(_forget);

  void _selectAll() =>
      _change(() => _selected.addAll([for (final r in widget.rows) r.key]));

  void _tap(int i) {
    if (_mouse) return _click(i);
    if (_picking) return _toggle(i);
    // Puts the keyboard away after a search.
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.rows[i].song != null) _play(i);
  }

  /// Selects like a file manager does.
  void _click(int i) {
    _focus.requestFocus();
    final keys = HardwareKeyboard.instance;
    final add = keys.isControlPressed || keys.isMetaPressed;
    // Not found if the search hides it.
    final from = keys.isShiftPressed
        ? widget.rows.indexWhere((r) => r.key == _anchor)
        : -1;
    if (from >= 0) {
      _change(() {
        if (!add) _selected.clear();
        for (var k = min(from, i); k <= max(from, i); k++) {
          _selected.add(widget.rows[k].key);
        }
      });
    } else if (add) {
      _toggle(i);
    } else {
      _selectOnly(i);
    }
  }

  void _selectOnly(int i) => _change(() {
    _anchor = widget.rows[i].key;
    _selected
      ..clear()
      ..add(_anchor!);
  });

  void _play(int i) {
    final songs = [
      for (final r in widget.rows)
        if (r.song != null) r.song!,
    ];
    final at = widget.rows.take(i).where((r) => r.song != null).length;
    AppScope.of(context).player.playFrom(songs, at);
  }

  /// What an action on [row] applies to: the selection, if it is part of it.
  List<SongRow> _targets(int row) =>
      _selected.contains(widget.rows[row].key) ? _chosen : [widget.rows[row]];

  Future<void> _menu(Offset at, int row) async {
    if (_mouse && !_selected.contains(widget.rows[row].key)) _selectOnly(row);
    final targets = _targets(row), songs = _songs(targets);
    await showActions(context, at, [
      if (songs.isNotEmpty)
        for (final item in songActions(context, songs))
          if (item case PopupMenuItem(:final value?, :final child))
            PopupMenuItem(
              value: () {
                value();
                _done();
              },
              child: child,
            ),
      if (widget.playlist != null)
        PopupMenuItem(
          value: () => _remove(targets),
          child: const Text('Remove from playlist'),
        ),
      if (platform.canShowFolders && targets.length == 1 && songs.isNotEmpty)
        showInFolderAction(context, songs.single),
      if (!_mouse && !_picking)
        PopupMenuItem(value: () => _toggle(row), child: const Text('Select')),
    ]);
  }

  List<Song> _songs(List<SongRow> rows) => [for (final r in rows) ?r.song];

  /// Leaves the phone's select mode once its songs have been dealt with.
  void _done() {
    if (_picking) _clear();
  }

  void _queue(List<SongRow> rows) {
    AppScope.of(context).player.addToQueue(_songs(rows));
    _done();
  }

  void _addTo(List<SongRow> rows) {
    addToPlaylist(context, _songs(rows));
    _done();
  }

  void _remove(List<SongRow> rows) {
    final app = AppScope.of(context), playlist = widget.playlist!;
    final indexes = {for (final r in rows) r.index};
    _forget();
    app.tryEdit(() => app.playlists.removeAt(playlist, indexes));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PopScope(
      canPop: !_picking,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _clear();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _clear,
          const SingleActivator(LogicalKeyboardKey.keyA, control: true):
              _selectAll,
          const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
              _selectAll,
        },
        child: Focus(focusNode: _focus, child: _list(context, app)),
      ),
    );
  }

  Widget _list(BuildContext context, AppModel app) => Column(
    children: [
      if (_picking) _selectionBar(context),
      if (widget.rows.isEmpty)
        Expanded(child: Center(child: widget.empty))
      else
        Expanded(
          child: ListenableBuilder(
            listenable: app.player,
            builder: (context, _) {
              final playing = app.player.queue.current;
              return LayoutBuilder(
                builder: (context, size) {
                  final wide = size.maxWidth >= 640;
                  final extent = _extent = wide ? 46.0 : 60.0;
                  Widget row(BuildContext _, int i) =>
                      _row(context, i, wide, playing);
                  final list = Scrollbar(
                    key: _listKey,
                    controller: _scroll,
                    interactive: true,
                    child: widget.reorderable && !_mouse && !_picking
                        ? ReorderableListView.builder(
                            scrollController: _scroll,
                            buildDefaultDragHandles: false,
                            itemExtent: extent,
                            itemCount: widget.rows.length,
                            itemBuilder: row,
                            onReorderItem: (from, to) => app.tryEdit(
                              () => app.playlists.move(
                                widget.playlist!,
                                from,
                                to,
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            itemExtent: extent,
                            itemCount: widget.rows.length,
                            itemBuilder: row,
                          ),
                  );
                  if (!wide) return list;
                  return Column(
                    children: [
                      const _ColumnTitles(),
                      Expanded(child: list),
                    ],
                  );
                },
              );
            },
          ),
        ),
      if (_mouse && _hidden > 0) _hiddenNote(),
    ],
  );

  /// How many selected rows the search leaves out.
  int get _hidden =>
      _selected.length -
      widget.rows.where((r) => _selected.contains(r.key)).length;

  String get _selectedText {
    final hidden = _hidden;
    return '${_selected.length} selected'
        '${hidden == 0 ? '' : ', $hidden not shown'}';
  }

  /// Says that a menu acts on more than what can be seen.
  Widget _hiddenNote() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 4, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            _selectedText,
            style: const TextStyle(color: Grays.faint),
          ),
        ),
        TextButton(onPressed: _clear, child: const Text('Clear selection')),
      ],
    ),
  );

  Widget _selectionBar(BuildContext context) {
    final rows = _chosen;
    return Material(
      color: Grays.raised,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Clear selection',
            onPressed: _clear,
            icon: const Icon(Icons.close),
          ),
          Expanded(child: Text(_selectedText)),
          IconButton(
            tooltip: 'Select all',
            onPressed: _selectAll,
            icon: const Icon(Icons.select_all),
          ),
          IconButton(
            tooltip: 'Add to queue',
            onPressed: () => _queue(rows),
            icon: const Icon(Icons.queue),
          ),
          IconButton(
            tooltip: 'Add to playlist',
            onPressed: () => _addTo(rows),
            icon: const Icon(Icons.playlist_add),
          ),
          if (widget.playlist != null)
            IconButton(
              tooltip: 'Remove from playlist',
              onPressed: () => _remove(rows),
              icon: const Icon(Icons.playlist_remove),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, int i, bool wide, String? current) {
    final row = widget.rows[i], player = AppScope.of(context).player;
    final isCurrent = row.song != null && row.song!.path == current;
    final child = _Row(
      key: ValueKey(i),
      row: row,
      number: i + 1,
      wide: wide,
      mouse: _mouse,
      picking: _picking,
      selected: _selected.contains(row.key),
      current: isCurrent,
      playing: isCurrent && player.playing,
      dragIndex: widget.reorderable && !_mouse && !_picking ? i : null,
      onTap: () => _tap(i),
      onPlay: () => isCurrent ? player.toggle() : _play(i),
      onMenu: (at) => _menu(at, i),
      // On a phone, a tap anywhere on the row plays the song.
      onSearch: _mouse ? widget.onSearch : null,
    );
    return _mouse ? _draggable(context, i, child) : child;
  }

  /// With a mouse, rows can be dragged onto a playlist in the sidebar, or up
  /// and down to reorder the playlist that is shown.
  Widget _draggable(BuildContext context, int i, Widget child) {
    final targets = _targets(i);
    final drag = SongDrag(_songs(targets), widget.playlist?.name, {
      for (final t in targets) t.index,
    });
    final label = targets.length == 1
        ? widget.rows[i].title
        : count(targets.length);
    if (!widget.reorderable) {
      return DragItem(data: drag, label: label, child: child);
    }
    return DropLine(
      top: _dropAt == i,
      bottom: _dropAt == i + 1 && i + 1 == widget.rows.length,
      child: DragItem(
        data: drag,
        label: label,
        onMove: (at) {
          final to = _landing(at);
          if (to != _dropAt) setState(() => _dropAt = to);
        },
        onEnd: (accepted) {
          final to = _dropAt;
          if (to == null) return;
          setState(() => _dropAt = null);
          if (!accepted) _moveTo(to, drag.indexes);
        },
        child: child,
      ),
    );
  }

  /// The row that something dropped at [at] would land in front of. Above and
  /// below the list count as its edges, as that is where a long drag ends up.
  int? _landing(Offset at) {
    final box = _listKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return null;
    final p = box.globalToLocal(at);
    if (p.dx < 0 || p.dx > box.size.width) return null;
    final y = p.dy.clamp(0, box.size.height) + _scroll.offset;
    return (y / _extent).round().clamp(0, widget.rows.length);
  }

  void _moveTo(int at, Set<int> indexes) {
    final app = AppScope.of(context);
    _clear();
    app.tryEdit(() => app.playlists.moveBefore(widget.playlist!, indexes, at));
  }
}

// Shared by the rows and the titles above them, so that they line up.
Widget _columns({
  required Widget number,
  required Widget title,
  required Widget artist,
  required Widget album,
  required Widget like,
  required Widget time,
  required Widget actions,
}) => Row(
  children: [
    SizedBox(width: 40, child: Center(child: number)),
    const SizedBox(width: 8),
    Expanded(flex: 5, child: title),
    const SizedBox(width: 16),
    Expanded(flex: 3, child: artist),
    const SizedBox(width: 16),
    Expanded(flex: 3, child: album),
    SizedBox(width: 44, child: Center(child: like)),
    SizedBox(
      width: 52,
      child: Align(alignment: Alignment.centerRight, child: time),
    ),
    SizedBox(
      width: 76,
      child: Align(alignment: Alignment.centerRight, child: actions),
    ),
  ],
);

class _ColumnTitles extends StatelessWidget {
  const _ColumnTitles();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall!
        .copyWith(color: Grays.faint);
    Widget t(String s) => Text(s, style: style);
    return Container(
      height: 30,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Grays.hover)),
      ),
      child: _columns(
        number: t('#'),
        title: t('Title'),
        artist: t('Artist'),
        album: t('Album'),
        like: const SizedBox.shrink(),
        time: const Icon(
          Icons.schedule_rounded,
          size: 16,
          color: Grays.faint,
          semanticLabel: 'Length',
        ),
        actions: const SizedBox.shrink(),
      ),
    );
  }
}

class _Row extends StatefulWidget {
  final SongRow row;
  final int number;
  final bool wide, mouse, picking, selected, current, playing;
  final int? dragIndex;
  final VoidCallback onTap, onPlay;
  final void Function(Offset) onMenu;
  final void Function(String query)? onSearch;
  const _Row({
    super.key,
    required this.row,
    required this.number,
    required this.wide,
    required this.mouse,
    required this.picking,
    required this.selected,
    required this.current,
    required this.playing,
    required this.dragIndex,
    required this.onTap,
    required this.onPlay,
    required this.onMenu,
    required this.onSearch,
  });

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hover = false;
  Offset _touch = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final w = widget, song = w.row.song;
    final accent = Theme.of(context).colorScheme.primary;
    final text = Theme.of(context).textTheme;
    final faint = text.bodyMedium!.copyWith(
      color: Grays.faint,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    const missing = 'Not on this device';
    Widget cell(String s) =>
        Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: faint);
    Widget links({bool artist = true, bool album = true}) => song == null
        ? cell(artist ? missing : '')
        : SongLinks(
            song,
            artist: artist,
            album: album,
            onSearch: w.onSearch,
            onSelect: w.onTap,
            style: faint,
          );
    final title = Text(
      w.row.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: text.bodyLarge!.copyWith(
        color: song == null
            ? const Color(0xFF76767D)
            : w.current
            ? accent
            : Grays.text,
      ),
    );
    final time = cell(
      song == null || song.durationMs == 0
          ? ''
          : clock(AppScope.of(context).loudness.lengthOf(song)),
    );
    final tick = w.picking
        ? Checkbox(value: w.selected, onChanged: (_) => w.onTap())
        : null;
    // Only a click on this plays the song; the rest of the row selects it.
    final playButton = Stack(
      alignment: Alignment.center,
      children: [
        if (!_hover || song == null)
          w.current
              ? Icon(
                  Icons.graphic_eq_rounded,
                  size: 18,
                  color: accent,
                  semanticLabel: 'Current song',
                )
              : ExcludeSemantics(child: cell('${w.number}')),
        if (song != null)
          Opacity(
            opacity: _hover ? 1 : 0,
            alwaysIncludeSemantics: true,
            child: IconButton(
              tooltip: '${w.playing ? 'Pause' : 'Play'} ${w.row.title}',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              iconSize: 22,
              color: Grays.text,
              icon: Icon(
                w.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
              onPressed: w.onPlay,
            ),
          ),
      ],
    );
    final showActions = _hover || !w.wide;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Stays in place while invisible, so keyboards and screen readers
        // can always reach it.
        Opacity(
          opacity: showActions ? 1 : 0,
          alwaysIncludeSemantics: true,
          child: Builder(
            builder: (context) => IconButton(
              tooltip: 'More',
              iconSize: 20,
              icon: Icon(
                w.wide ? Icons.more_horiz_rounded : Icons.more_vert_rounded,
              ),
              onPressed: () {
                final box = context.findRenderObject()! as RenderBox;
                w.onMenu(box.localToGlobal(box.size.center(Offset.zero)));
              },
            ),
          ),
        ),
        if (w.dragIndex case final index?)
          Opacity(
            opacity: showActions ? 1 : 0,
            child: ReorderableDragStartListener(
              index: index,
              child: const MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    size: 20,
                    color: Grays.faint,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
      child: Material(
        color: w.selected ? Grays.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onHover: (h) => setState(() => _hover = h),
          // The usual hover color would hide that the row is selected.
          hoverColor: w.selected ? Grays.selectedHover : null,
          onTap: w.onTap,
          onTapDown: (d) => _touch = d.globalPosition,
          // Touch and hold is a phone's right-click.
          onLongPress: w.mouse ? null : () => w.onMenu(_touch),
          onSecondaryTapUp: (d) => w.onMenu(d.globalPosition),
          child: w.wide
              ? _columns(
                  number: w.mouse ? playButton : tick ?? cell('${w.number}'),
                  title: title,
                  artist: links(album: false),
                  album: links(artist: false),
                  like: song == null
                      ? const SizedBox.shrink()
                      : LikeButton(song, size: 18, compact: true),
                  time: time,
                  actions: actions,
                )
              : Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    children: [
                      if (w.mouse) ...[
                        SizedBox(width: 40, child: playButton),
                        const SizedBox(width: 4),
                      ] else if (tick != null) ...[
                        tick,
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title,
                            if ((song?.subtitle ?? missing).isNotEmpty) ...[
                              const SizedBox(height: 2),
                              links(),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      time,
                      if (song != null && !w.picking)
                        LikeButton(song, compact: true),
                      actions,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
