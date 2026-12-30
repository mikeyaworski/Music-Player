import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/playlists.dart';
import '../core/shortcuts.dart';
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

  /// When it was put in the playlist, if that is known.
  final DateTime? added;

  /// [copy] counts up if a playlist file has the same song several times.
  SongRow(Song this.song, this.index, {int copy = 0, this.added})
    : title = song.title,
      key = '$copy ${song.path}';
  SongRow.missing(PlaylistEntry e, this.index, {int copy = 0})
    : song = null,
      added = e.added,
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

/// Gives keys to the list that is shown, and brings songs into view.
class SongListKeys {
  /// Selects a song and scrolls to it.
  void Function(Song song)? show;

  /// Returns false if the list has no use for the key.
  bool Function(Chord key, ShortcutAction? action, {required bool repeat})?
  onKey;
}

class SongList extends StatefulWidget {
  final SongListKeys keys;
  final List<SongRow> rows;

  /// Also those that the search leaves out. They can still be selected.
  final List<SongRow> all;

  /// Set when showing a playlist, which adds "remove".
  final Playlist? playlist;
  final bool reorderable;
  final Widget empty;

  /// What the rows are sorted by, if it isn't the list's own order.
  final ColumnSort? sort;
  final void Function(ColumnSort?) onSort;

  /// Called with a search when an artist or album is clicked.
  final void Function(String query) onSearch;
  const SongList({
    super.key,
    required this.keys,
    required this.rows,
    required this.all,
    required this.onSearch,
    required this.empty,
    required this.sort,
    required this.onSort,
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

  /// The key of the row that the arrow keys move from.
  String? _cursor;

  /// Whether the rows have yet to catch up with a move.
  bool _moving = false;

  /// The row that a dragged song would land in front of.
  int? _dropAt;
  final _listKey = GlobalKey();
  double _extent = 46; // Height of a row.

  bool get _mouse => !platform.isPhone;

  /// On a phone, selecting is a mode of its own: taps tick songs until none
  /// are left or it is closed.
  bool get _picking => !_mouse && _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.keys
      ..onKey = _onKey
      ..show = _show;
  }

  @override
  void didUpdateWidget(SongList old) {
    super.didUpdateWidget(old);
    _chosenCache = null;
    if (old.playlist?.name != widget.playlist?.name) _forget();
    if (old.sort != widget.sort) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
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
    // The next list may be there already.
    if (widget.keys.onKey == _onKey) widget.keys.onKey = null;
    if (widget.keys.show == _show) widget.keys.show = null;
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(int i) => _change(() {
    final key = widget.rows[i].key;
    if (!_selected.remove(key)) _selected.add(key);
    _anchor = _cursor = key;
  });

  void _forget() {
    _selected.clear();
    _anchor = _cursor = null;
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
    final from = keys.isShiftPressed ? _find(_anchor) : -1;
    if (from >= 0) {
      _selectRange(from, i, add: add);
    } else if (add) {
      _toggle(i);
    } else {
      _selectOnly(i);
    }
  }

  int _find(String? key) =>
      key == null ? -1 : widget.rows.indexWhere((r) => r.key == key);

  void _selectRange(int from, int to, {bool add = false}) => _change(() {
    if (!add) _selected.clear();
    for (var k = min(from, to); k <= max(from, to); k++) {
      _selected.add(widget.rows[k].key);
    }
    _cursor = widget.rows[to].key;
  });

  void _selectOnly(int i) => _change(() {
    _anchor = _cursor = widget.rows[i].key;
    _selected
      ..clear()
      ..add(_anchor!);
  });

  bool _onKey(Chord key, ShortcutAction? action, {required bool repeat}) {
    if (!_mouse) return false;
    if (action != null) return _run(action, repeat: repeat);
    if (key.alt) return false;
    if (key.ctrl) {
      if (key.shift || key.key != LogicalKeyboardKey.keyA) return false;
      _selectAll();
      return true;
    }
    if (key.key == LogicalKeyboardKey.escape) {
      if (_selected.isEmpty) return false;
      _clear();
      return true;
    }
    if (key.key == LogicalKeyboardKey.enter && key.plain) {
      final i = _find(_cursor);
      if (repeat || i < 0 || widget.rows[i].song == null || _onButton) {
        return false;
      }
      _play(i);
      return true;
    }
    return Chord.navigation.contains(key.key) &&
        _navigate(key.key, extend: key.shift);
  }

  /// Enter presses a button that was reached with Tab.
  bool get _onButton =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<InkWell>() !=
      null;

  /// Moves through the list like a file manager does.
  bool _navigate(LogicalKeyboardKey key, {required bool extend}) {
    final last = widget.rows.length - 1;
    if (last < 0 || !_scroll.hasClients) return false;
    final page = max(1, _scroll.position.viewportDimension ~/ _extent - 1);
    // Starts at the top of what is visible.
    var from = _find(_cursor);
    final fresh = from < 0;
    if (fresh) from = (_scroll.offset / _extent).ceil().clamp(0, last);
    final to = switch (key) {
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => last,
      LogicalKeyboardKey.pageUp => from - page,
      LogicalKeyboardKey.pageDown => from + page,
      _ when fresh => from,
      LogicalKeyboardKey.arrowUp => from - 1,
      _ => from + 1,
    }.clamp(0, last);
    _focus.requestFocus();
    if (extend) {
      final anchor = _find(_anchor);
      if (anchor < 0) _anchor = widget.rows[from].key;
      _selectRange(anchor < 0 ? from : anchor, to);
    } else {
      _selectOnly(to);
    }
    _reveal(to);
    return true;
  }

  void _show(Song song) {
    final i = widget.rows.indexWhere((r) => r.song?.path == song.path);
    if (i < 0) return;
    if (_mouse) {
      _focus.requestFocus();
      _selectOnly(i);
    }
    _reveal(i);
  }

  void _reveal(int i) {
    if (i < 0 || !_scroll.hasClients) return;
    final p = _scroll.position, top = i * _extent;
    if (top < p.pixels) {
      p.jumpTo(top);
    } else if (top + _extent > p.pixels + p.viewportDimension) {
      p.jumpTo(top + _extent - p.viewportDimension);
    }
  }

  /// Does what a shortcut says with the selected songs.
  bool _run(ShortcutAction action, {required bool repeat}) {
    if (!action.songs) return false;
    final app = AppScope.of(context), rows = _chosen, songs = _songs(rows);
    if (rows.isEmpty) {
      if (!repeat) app.say('Select a song first');
      return true;
    }
    switch (action) {
      case ShortcutAction.moveUp ||
          ShortcutAction.moveDown ||
          ShortcutAction.moveToTop ||
          ShortcutAction.moveToBottom:
        if (widget.reorderable) {
          _moveBy(action, rows);
        } else if (!repeat) {
          app.say(
            widget.playlist == null
                ? 'Only songs in a playlist can be moved'
                : widget.sort != null
                ? 'Go back to the playlist\'s own order to move songs'
                : 'Clear the search to move songs',
          );
        }
      case ShortcutAction.remove:
        if (widget.playlist == null) {
          app.say('Only songs in a playlist can be removed');
          break;
        }
        // So that the arrow keys go on from here.
        final after = _find(rows.last.key) + 1;
        final next = after > 0 && after < widget.rows.length
            ? widget.rows[after].key
            : null;
        _remove(rows);
        _cursor = next;
      case _ when songs.isEmpty:
        app.say('Not on this device');
      case ShortcutAction.playNext:
        app.controls.playNext(songs);
      case ShortcutAction.addToQueue:
        _queue(rows);
      case ShortcutAction.addToPlaylist:
        _addTo(rows);
      case ShortcutAction.like:
        final liked = songs.every(app.playlists.isLiked);
        app.tryEdit(() => app.playlists.setLiked(songs, !liked));
      case _ when songs.length > 1:
        app.say('Select a single song for that');
      case ShortcutAction.edit:
        editSong(context, songs.single);
      case ShortcutAction.showInFolder:
        if (platform.canShowFolders) app.showInFolder(songs.single);
      default:
        return false;
    }
    return true;
  }

  void _moveBy(ShortcutAction action, List<SongRow> rows) {
    // Keys can come in faster than the screen is drawn.
    if (_moving) return;
    final app = AppScope.of(context), playlist = widget.playlist!;
    final indexes = {for (final r in rows) r.index};
    final up =
        action == ShortcutAction.moveUp || action == ShortcutAction.moveToTop;
    app.tryEdit(() {
      if (action == ShortcutAction.moveToTop) {
        app.playlists.moveBefore(playlist, indexes, 0);
      } else if (action == ShortcutAction.moveToBottom) {
        app.playlists.moveBefore(playlist, indexes, playlist.entries.length);
      } else {
        app.playlists.step(playlist, indexes, up: up);
      }
    });
    _moving = true;
    WidgetsBinding.instance
      ..scheduleFrame()
      ..addPostFrameCallback((_) {
        _moving = false;
        if (!mounted || _chosen.isEmpty) return;
        _reveal(_find((up ? _chosen.first : _chosen.last).key));
      });
  }

  void _play(int i) {
    final songs = [
      for (final r in widget.rows)
        if (r.song != null) r.song!,
    ];
    final at = widget.rows.take(i).where((r) => r.song != null).length;
    AppScope.of(context).controls.playFrom(songs, at);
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
    AppScope.of(context).controls.addToQueue(_songs(rows));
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
      child: Focus(focusNode: _focus, child: _list(context, app)),
    );
  }

  Widget _list(BuildContext context, AppModel app) => Column(
    children: [
      if (_picking) ...[_selectionBar(context), const SizedBox(height: 4)],
      if (widget.rows.isEmpty)
        Expanded(child: Center(child: widget.empty))
      else
        Expanded(
          child: ListenableBuilder(
            listenable: app.controls,
            builder: (context, _) {
              final playing = app.controls.queue.current;
              return LayoutBuilder(
                builder: (context, size) {
                  final wide = size.maxWidth >= 640;
                  final dates = widget.playlist != null && size.maxWidth >= 812;
                  final extent = _extent = wide ? 46.0 : 60.0;
                  Widget row(BuildContext _, int i) =>
                      _row(context, i, wide, dates, playing);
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
                      _ColumnTitles(
                        dates: dates,
                        sort: widget.sort,
                        onSort: widget.onSort,
                      ),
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

  Widget _row(
    BuildContext context,
    int i,
    bool wide,
    bool dates,
    String? current,
  ) {
    final row = widget.rows[i], player = AppScope.of(context).controls;
    final isCurrent = row.song != null && row.song!.path == current;
    final child = _Row(
      key: ValueKey(i),
      row: row,
      number: i + 1,
      wide: wide,
      dates: dates,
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

/// Beside the text in a column, so that a title has some around it when it
/// lights up.
const _cellPadding = EdgeInsets.symmetric(horizontal: 6);

// Shared by the rows and the titles above them, so that they line up.
Widget _columns({
  required Widget number,
  required Widget title,
  required Widget artist,
  required Widget album,
  required Widget? added,
  required Widget like,
  required Widget time,
  required Widget actions,
}) => Row(
  children: [
    SizedBox(width: 40, child: Center(child: number)),
    const SizedBox(width: 2),
    Expanded(flex: 5, child: title),
    const SizedBox(width: 4),
    Expanded(flex: 3, child: artist),
    const SizedBox(width: 4),
    Expanded(flex: 3, child: album),
    if (added != null) ...[
      const SizedBox(width: 4),
      SizedBox(width: 138, child: added),
    ],
    SizedBox(width: 44, child: Center(child: like)),
    SizedBox(
      width: 58,
      child: Align(alignment: Alignment.centerRight, child: time),
    ),
    SizedBox(
      width: 76,
      child: Align(alignment: Alignment.centerRight, child: actions),
    ),
    const SizedBox(width: 4),
  ],
);

/// The same everywhere, whatever order a country has for dates.
String _dayAndTime(DateTime? time) =>
    time?.toLocal().toIso8601String().substring(0, 16).replaceFirst('T', ' ') ??
    '';

/// The titles of the columns. A click sorts by one.
class _ColumnTitles extends StatelessWidget {
  final bool dates;
  final ColumnSort? sort;
  final void Function(ColumnSort?) onSort;
  const _ColumnTitles({
    required this.dates,
    required this.sort,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall!;
    Widget t(SongColumn column) {
      final on = sort?.by == column;
      final color = on ? Grays.text : Grays.faint;
      return Align(
        alignment: column == SongColumn.length
            ? Alignment.centerRight
            : Alignment.centerLeft,
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            mouseCursor: SystemMouseCursors.click,
            onTap: () => onSort(nextSort(sort, column)),
            child: Padding(
              padding: _cellPadding.copyWith(top: 4, bottom: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (column == SongColumn.length)
                    Icon(
                      Icons.schedule_rounded,
                      size: 16,
                      color: color,
                      semanticLabel: column.label,
                    )
                  else
                    Flexible(
                      child: Text(
                        column.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(color: color),
                      ),
                    ),
                  if (on) ...[
                    const SizedBox(width: 4),
                    Icon(
                      sort!.down
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_upward_rounded,
                      size: 14,
                      color: color,
                      semanticLabel: sort!.down ? 'descending' : 'ascending',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 30,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Grays.hover)),
      ),
      child: _columns(
        number: Text('#', style: style.copyWith(color: Grays.faint)),
        title: t(SongColumn.title),
        artist: t(SongColumn.artist),
        album: t(SongColumn.album),
        added: dates ? t(SongColumn.added) : null,
        like: const SizedBox.shrink(),
        time: t(SongColumn.length),
        actions: const SizedBox.shrink(),
      ),
    );
  }
}

class _Row extends StatefulWidget {
  final SongRow row;
  final int number;
  final bool wide, dates, mouse, picking, selected, current, playing;
  final int? dragIndex;
  final VoidCallback onTap, onPlay;
  final void Function(Offset) onMenu;
  final void Function(String query)? onSearch;
  const _Row({
    super.key,
    required this.row,
    required this.number,
    required this.wide,
    required this.dates,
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
    Widget inColumn(Widget child) =>
        Padding(padding: _cellPadding, child: child);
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
            child: DragHandle(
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
                  title: inColumn(title),
                  artist: inColumn(links(album: false)),
                  album: inColumn(links(artist: false)),
                  added: w.dates
                      ? inColumn(cell(_dayAndTime(w.row.added)))
                      : null,
                  like: song == null
                      ? const SizedBox.shrink()
                      : LikeButton(song, size: 18, compact: true),
                  time: inColumn(time),
                  actions: actions,
                )
              : Padding(
                  padding: const EdgeInsets.only(left: 8, right: 4),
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
