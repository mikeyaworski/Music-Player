import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/playlists.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'dialogs.dart';
import 'theme.dart';

/// One row: a song, or a playlist line whose song isn't on this device.
class SongRow {
  final Song? song;
  final String title;

  /// Position in the playlist, which differs from the row while searching.
  final int index;
  SongRow(Song this.song, this.index) : title = song.title;
  SongRow.missing(PlaylistEntry e, this.index)
    : song = null,
      title = e.label.isNotEmpty ? e.label : baseTitle(e.path);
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

  /// Set when showing a playlist, which adds "remove".
  final Playlist? playlist;
  final bool reorderable;
  final Widget empty;
  const SongList({
    super.key,
    required this.rows,
    required this.empty,
    this.playlist,
    this.reorderable = false,
  });

  @override
  State<SongList> createState() => _SongListState();
}

class _SongListState extends State<SongList> {
  final _scroll = ScrollController();
  final Set<int> _selected = {}; // Row numbers.
  int _anchor = 0;

  /// The row that a dragged song would land in front of.
  int? _dropAt;
  EdgeDraggingAutoScroller? _edgeScroll;

  static final bool _mouse = !platform.isPhone;

  @override
  void didUpdateWidget(SongList old) {
    super.didUpdateWidget(old);
    // Row numbers now mean other songs, so don't act on a stale selection.
    if (old.rows.length != widget.rows.length ||
        old.playlist?.name != widget.playlist?.name ||
        !identical(old.rows, widget.rows) && _rowsDiffer(old.rows)) {
      _selected.clear();
    }
  }

  bool _rowsDiffer(List<SongRow> old) => _selected.any(
    (i) =>
        old[i].song?.path != widget.rows[i].song?.path ||
        old[i].title != widget.rows[i].title,
  );

  @override
  void dispose() {
    _edgeScroll?.stopAutoScroll();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(int i) => setState(() {
    _selected.contains(i) ? _selected.remove(i) : _selected.add(i);
    _anchor = i;
  });

  void _tap(int i) {
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) {
      setState(() {
        for (
          var k = _anchor < i ? _anchor : i;
          k <= (_anchor < i ? i : _anchor);
          k++
        ) {
          _selected.add(k);
        }
      });
    } else if (_selected.isNotEmpty ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      _toggle(i);
    } else if (widget.rows[i].song case final song?) {
      _anchor = i;
      // Puts the keyboard away after a search.
      if (platform.isPhone) FocusManager.instance.primaryFocus?.unfocus();
      final songs = [
        for (final r in widget.rows)
          if (r.song != null) r.song!,
      ];
      final at = widget.rows.take(i).where((r) => r.song != null).length;
      assert(identical(songs[at], song));
      AppScope.of(context).player.playFrom(songs, at);
    }
  }

  List<int> _targets(int? row) => row == null || _selected.contains(row)
      ? (_selected.toList()..sort())
      : [row];

  Future<void> _menu(Offset at, int row) async {
    final targets = _targets(row);
    final screen = Overlay.of(context).context.size!;
    final action = await showMenu<void Function(List<int>)>(
      context: context,
      position: RelativeRect.fromLTRB(
        at.dx,
        at.dy,
        screen.width - at.dx,
        screen.height - at.dy,
      ),
      items: [
        if (targets.any((i) => widget.rows[i].song != null)) ...[
          PopupMenuItem(value: _playNext, child: const Text('Play next')),
          PopupMenuItem(value: _queue, child: const Text('Add to queue')),
          PopupMenuItem(value: _addTo, child: const Text('Add to playlist…')),
        ],
        if (widget.playlist != null)
          PopupMenuItem(
            value: _remove,
            child: const Text('Remove from playlist'),
          ),
        if (platform.canShowFolders &&
            targets.length == 1 &&
            widget.rows[targets.single].song != null)
          PopupMenuItem(
            value: (t) =>
                AppScope.of(context).showInFolder(widget.rows[t.single].song!),
            child: const Text('Show in folder'),
          ),
        PopupMenuItem(
          value: (t) => setState(() => _selected.addAll(t)),
          child: const Text('Select'),
        ),
      ],
    );
    if (action != null && mounted) action(targets);
  }

  List<Song> _songs(List<int> rows) => [
    for (final i in rows)
      if (widget.rows[i].song != null) widget.rows[i].song!,
  ];

  void _done() => setState(_selected.clear);

  void _playNext(List<int> rows) {
    AppScope.of(context).player.playNext(_songs(rows));
    _done();
  }

  void _queue(List<int> rows) {
    AppScope.of(context).player.addToQueue(_songs(rows));
    _done();
  }

  void _addTo(List<int> rows) {
    addToPlaylist(context, _songs(rows));
    _done();
  }

  void _remove(List<int> rows) {
    final app = AppScope.of(context), playlist = widget.playlist!;
    final indexes = {for (final i in rows) widget.rows[i].index};
    _selected.clear();
    app.tryEdit(() => app.playlists.removeAt(playlist, indexes));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (widget.rows.isEmpty) return Center(child: widget.empty);
    return PopScope(
      canPop: _selected.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _done();
      },
      child: Column(
        children: [
          if (_selected.isNotEmpty) _selectionBar(context),
          Expanded(
            child: ListenableBuilder(
              listenable: app.player,
              builder: (context, _) {
                final playing = app.player.queue.current;
                return LayoutBuilder(
                  builder: (context, size) {
                    final wide = size.maxWidth >= 640;
                    final extent = wide ? 46.0 : 60.0;
                    Widget row(BuildContext _, int i) =>
                        _row(context, i, wide, playing);
                    final list = Scrollbar(
                      controller: _scroll,
                      interactive: true,
                      child: widget.reorderable && !_mouse && _selected.isEmpty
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
        ],
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final rows = _targets(null);
    return Material(
      color: Grays.raised,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Clear selection',
            onPressed: _done,
            icon: const Icon(Icons.close),
          ),
          Expanded(child: Text('${rows.length} selected')),
          IconButton(
            tooltip: 'Select all',
            onPressed: () => setState(
              () =>
                  _selected.addAll(List.generate(widget.rows.length, (i) => i)),
            ),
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

  Widget _row(BuildContext context, int i, bool wide, String? playing) {
    final row = widget.rows[i];
    final child = _Row(
      key: ValueKey(i),
      row: row,
      number: i + 1,
      wide: wide,
      selected: _selected.contains(i),
      current: row.song != null && row.song!.path == playing,
      dragIndex: widget.reorderable && !_mouse && _selected.isEmpty ? i : null,
      onTap: () => _tap(i),
      onSelect: () => _toggle(i),
      onMenu: (at) => _menu(at, i),
    );
    return _mouse ? _draggable(context, i, child) : child;
  }

  /// With a mouse, rows can be dragged onto a playlist in the sidebar, or up
  /// and down to reorder the playlist that is shown.
  Widget _draggable(BuildContext context, int i, Widget child) {
    final targets = _selected.contains(i) ? _targets(i) : [i];
    final drag = SongDrag(_songs(targets), widget.playlist?.name, {
      for (final t in targets) widget.rows[t].index,
    });
    final draggable = Draggable<SongDrag>(
      data: drag,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragLabel(
        targets.length == 1 ? widget.rows[i].title : count(targets.length),
      ),
      onDragUpdate: (d) => _scrollAtEdges(context, d.globalPosition),
      onDragEnd: (_) {
        _edgeScroll?.stopAutoScroll();
        if (mounted) setState(() => _dropAt = null);
      },
      child: child,
    );
    if (!widget.reorderable) return draggable;

    int landing(BuildContext row, Offset at) {
      final box = row.findRenderObject()! as RenderBox;
      return box.globalToLocal(at).dy < box.size.height / 2 ? i : i + 1;
    }

    final accent = Theme.of(context).colorScheme.primary;
    return Builder(
      builder: (rowContext) => DragTarget<SongDrag>(
        onWillAcceptWithDetails: (d) =>
            d.data.playlist == widget.playlist!.name,
        onMove: (d) {
          final at = landing(rowContext, d.offset);
          if (at != _dropAt) setState(() => _dropAt = at);
        },
        onLeave: (_) => setState(() => _dropAt = null),
        onAcceptWithDetails: (d) {
          final app = AppScope.of(context), at = landing(rowContext, d.offset);
          _selected.clear();
          app.tryEdit(
            () =>
                app.playlists.moveBefore(widget.playlist!, d.data.indexes, at),
          );
        },
        builder: (_, _, _) => Stack(
          children: [
            Positioned.fill(child: draggable),
            for (final (edge, row) in [(true, i), (false, i + 1)])
              if (_dropAt == row && (edge || row == widget.rows.length))
                Positioned(
                  left: 12,
                  right: 12,
                  top: edge ? 0 : null,
                  bottom: edge ? null : 0,
                  child: Container(height: 2, color: accent),
                ),
          ],
        ),
      ),
    );
  }

  void _scrollAtEdges(BuildContext context, Offset at) {
    if (!_scroll.hasClients) return;
    final view = _scroll.position.context.notificationContext;
    final state = view == null ? null : Scrollable.maybeOf(view);
    if (state == null) return;
    if (_edgeScroll?.scrollable != state) {
      _edgeScroll = EdgeDraggingAutoScroller(state, velocityScalar: 20);
    }
    _edgeScroll!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: at, width: 1, height: 60),
    );
  }
}

class _DragLabel extends StatelessWidget {
  final String text;
  const _DragLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 14, top: 10),
    child: Material(
      color: Theme.of(context).colorScheme.primary,
      borderRadius: BorderRadius.circular(6),
      elevation: 8,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
      ),
    ),
  );
}

// Shared by the rows and the titles above them, so that they line up.
Widget _columns({
  required Widget number,
  required Widget title,
  required Widget artist,
  required Widget album,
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
    const SizedBox(width: 12),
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
  final bool wide, selected, current;
  final int? dragIndex;
  final VoidCallback onTap, onSelect;
  final void Function(Offset) onMenu;
  const _Row({
    super.key,
    required this.row,
    required this.number,
    required this.wide,
    required this.selected,
    required this.current,
    required this.dragIndex,
    required this.onTap,
    required this.onSelect,
    required this.onMenu,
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
      song == null || song.durationMs == 0 ? '' : clock(song.durationMs),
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
        color: w.selected ? Grays.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onHover: (h) => setState(() => _hover = h),
          onTap: w.onTap,
          onTapDown: (d) => _touch = d.globalPosition,
          // Touch and hold is a phone's right-click.
          onLongPress: platform.isPhone ? () => w.onMenu(_touch) : w.onSelect,
          onSecondaryTapUp: (d) => w.onMenu(d.globalPosition),
          child: w.wide
              ? _columns(
                  number: w.selected
                      ? Icon(Icons.check_rounded, size: 18, color: accent)
                      : _hover && song != null
                      ? const Icon(Icons.play_arrow_rounded, size: 20)
                      : w.current
                      ? Icon(
                          Icons.graphic_eq_rounded,
                          size: 18,
                          color: accent,
                          semanticLabel: 'Current song',
                        )
                      : cell('${w.number}'),
                  title: title,
                  artist: cell(song?.artist ?? missing),
                  album: cell(song?.album ?? ''),
                  time: time,
                  actions: actions,
                )
              : Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    children: [
                      if (w.selected)
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Icon(Icons.check_rounded, color: accent),
                        ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title,
                            if ((song?.subtitle ?? missing).isNotEmpty) ...[
                              const SizedBox(height: 2),
                              cell(song?.subtitle ?? missing),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      time,
                      actions,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
