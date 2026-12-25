import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/play_queue.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import '../player.dart';
import 'dialogs.dart';
import 'drag_item.dart';
import 'like_button.dart';
import 'song_links.dart';
import 'song_list.dart';
import 'theme.dart';

/// Playback controls along the bottom of the window.
class PlayerBar extends StatelessWidget {
  final bool wide;
  final void Function(String query) onSearch;
  const PlayerBar({super.key, required this.wide, required this.onSearch});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), player = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, app.library]),
      builder: (context, _) {
        if (player.current == null && player.queue.queued.isEmpty) {
          return const SizedBox.shrink();
        }
        return wide ? _wide(context, app) : _narrow(context, app);
      },
    );
  }

  Widget _wide(BuildContext context, AppModel app) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
    child: Row(
      children: [
        Expanded(flex: 3, child: _Title(app.player, onSearch: onSearch)),
        Expanded(
          flex: 5,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [_Buttons(app.player), _SeekBar(app.player)],
          ),
        ),
        Expanded(
          flex: 3,
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 200,
              child: ValueListenableBuilder(
                valueListenable: app.volume,
                builder: (_, volume, _) => Row(
                  children: [
                    IconButton(
                      tooltip: volume == 0 ? 'Unmute' : 'Mute',
                      iconSize: 20,
                      onPressed: app.toggleMute,
                      icon: Icon(
                        volume == 0
                            ? Icons.volume_off_rounded
                            : volume < 50
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded,
                      ),
                    ),
                    Expanded(
                      child: ThinSlider(
                        value: volume,
                        max: 100,
                        onChanged: app.setVolume,
                        onChangeEnd: (v) => app.setVolume(v, done: true),
                        semantic: (v) => 'Volume ${v.round()}%',
                      ),
                    ),
                    // Keeps its place, so that the slider stays put.
                    Visibility(
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      visible: !app.player.playing,
                      child: IconButton(
                        tooltip: 'Clear player',
                        iconSize: 20,
                        onPressed: app.clearPlayer,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// A floating card on phones; tapping it opens the full controls, and
  /// swiping it down while paused clears the player.
  Widget _narrow(BuildContext context, AppModel app) => Dismissible(
    key: const ValueKey('player'),
    direction: app.player.playing
        ? DismissDirection.none
        : DismissDirection.down,
    resizeDuration: null,
    onDismissed: (_) => app.clearPlayer(),
    // The key keeps the button's ripple going when the direction changes.
    child: KeyedSubtree(
      key: GlobalObjectKey(app.player),
      child: _card(context, app.player),
    ),
  );

  Widget _card(BuildContext context, PlayerController player) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
    child: Material(
      color: Grays.raised,
      borderRadius: panelRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: () => _expand(context, player),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(child: _Title(player)),
                  IconButton(
                    tooltip: player.playing ? 'Pause' : 'Play',
                    iconSize: 30,
                    color: Colors.white,
                    onPressed: player.toggle,
                    icon: Icon(
                      player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    iconSize: 28,
                    onPressed: player.next,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                ],
              ),
            ),
            ValueListenableBuilder(
              valueListenable: player.position,
              builder: (_, ms, _) => LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: Colors.transparent,
                value: player.durationMs == 0
                    ? 0
                    : (ms / player.durationMs).clamp(0.0, 1.0),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  void _expand(BuildContext context, PlayerController player) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => ListenableBuilder(
          listenable: player,
          builder: (context, _) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Title(
                    player,
                    large: true,
                    onClear: () {
                      Navigator.pop(context);
                      AppScope.of(context).clearPlayer();
                    },
                    onSearch: (query) {
                      Navigator.pop(context);
                      onSearch(query);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (player.current case final song?)
                    LikeButton(song, size: 28),
                  const SizedBox(height: 12),
                  _SeekBar(player, touch: true),
                  const SizedBox(height: 12),
                  _Buttons(player, large: true),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Title extends StatelessWidget {
  final PlayerController player;
  final bool large;

  /// Left out where a tap on the artist should do the same as next to it.
  final void Function(String query)? onSearch;

  /// Clears the player, where that takes more than just doing so.
  final VoidCallback? onClear;
  const _Title(this.player, {this.large = false, this.onSearch, this.onClear});

  void _menu(BuildContext context, Offset at, Song song) => showPlayerMenu(
    context,
    at,
    song,
    onClear: player.playing
        ? null
        : onClear ?? AppScope.of(context).clearPlayer,
  );

  @override
  Widget build(BuildContext context) {
    final song = player.current;
    final text = Theme.of(context).textTheme;
    final title = Column(
      crossAxisAlignment: large
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          song?.title ?? 'Queue ready',
          maxLines: large ? 3 : 1,
          textAlign: large ? TextAlign.center : null,
          overflow: TextOverflow.ellipsis,
          style: large
              ? text.headlineSmall
              : text.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
        ),
        if (song != null && song.subtitle.isNotEmpty)
          SongLinks(
            song,
            onSearch: onSearch,
            maxLines: large ? 2 : 1,
            textAlign: large ? TextAlign.center : null,
            style: text.bodyMedium!.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
    if (song == null) return title;
    final area = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (d) => _menu(context, d.globalPosition, song),
      // Touch and hold is a phone's right-click.
      onLongPressStart: platform.isPhone
          ? (d) => _menu(context, d.globalPosition, song)
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: large
            ? title
            : Row(
                children: [
                  // In the small bar the heart stays with the other buttons.
                  Flexible(
                    fit: onSearch == null ? FlexFit.tight : FlexFit.loose,
                    child: title,
                  ),
                  const SizedBox(width: 4),
                  LikeButton(song),
                ],
              ),
      ),
    );
    // Only the wide layout shows playlists to drop it on.
    if (large || onSearch == null || platform.isPhone) return area;
    return DragItem(
      data: SongDrag([song], null, const {}),
      label: song.title,
      child: area,
    );
  }
}

class _Buttons extends StatelessWidget {
  final PlayerController player;
  final bool large;
  const _Buttons(this.player, {this.large = false});

  @override
  Widget build(BuildContext context) {
    final queue = player.queue;
    return Row(
      mainAxisAlignment: large
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.center,
      children: [
        _Mode(
          tooltip: queue.shuffle ? 'Shuffle is on' : 'Shuffle is off',
          icon: Icons.shuffle_rounded,
          on: queue.shuffle,
          size: large ? 26 : 20,
          onPressed: () => player.setShuffle(!queue.shuffle),
        ),
        IconButton(
          tooltip: 'Previous',
          iconSize: large ? 44 : 28,
          onPressed: player.previous,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: RoundPlayButton(
            size: large ? 68 : 36,
            accent: large,
            playing: player.playing,
            tooltip: player.playing ? 'Pause' : 'Play',
            onPressed: player.toggle,
          ),
        ),
        IconButton(
          tooltip: 'Next',
          iconSize: large ? 44 : 28,
          onPressed: player.next,
          icon: const Icon(Icons.skip_next_rounded),
        ),
        _Mode(
          tooltip: switch (queue.repeat) {
            LoopMode.off => 'Repeat is off',
            LoopMode.all => 'Repeating all',
            LoopMode.one => 'Repeating one song',
          },
          icon: queue.repeat == LoopMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          on: queue.repeat != LoopMode.off,
          size: large ? 26 : 20,
          onPressed: player.cycleRepeat,
        ),
      ],
    );
  }
}

/// Shuffle or repeat: accent colored with a dot below while on.
class _Mode extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final bool on;
  final double size;
  final VoidCallback onPressed;
  const _Mode({
    required this.tooltip,
    required this.icon,
    required this.on,
    required this.size,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        IconButton(
          tooltip: tooltip,
          iconSize: size,
          style: on
              ? ButtonStyle(foregroundColor: WidgetStatePropertyAll(accent))
              : null,
          onPressed: onPressed,
          icon: Icon(icon),
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: CircleAvatar(radius: 2, backgroundColor: accent),
          ),
      ],
    );
  }
}

class _SeekBar extends StatefulWidget {
  final PlayerController player;
  final bool touch;
  const _SeekBar(this.player, {this.touch = false});
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final total = player.durationMs.toDouble();
    return ValueListenableBuilder(
      valueListenable: player.position,
      builder: (_, ms, _) {
        final at = (_dragging ?? ms.toDouble()).clamp(0.0, total);
        final slider = ThinSlider(
          value: at,
          max: total == 0 ? 1 : total,
          alwaysShowThumb: widget.touch,
          semantic: (v) => clock(v.round()),
          onChanged: total == 0 ? null : (v) => setState(() => _dragging = v),
          onChangeEnd: (v) {
            player.seek(v.round());
            setState(() => _dragging = null);
          },
        );
        final style = Theme.of(context).textTheme.bodySmall!.copyWith(
          color: Grays.faint,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        final now = Text(clock(at.round()), style: style);
        final end = Text(clock(player.durationMs), style: style);
        if (widget.touch) {
          return Column(
            children: [
              slider,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [now, end],
                ),
              ),
            ],
          );
        }
        return SizedBox(
          height: 24,
          child: Row(
            children: [
              SizedBox(
                width: 48,
                child: Align(alignment: Alignment.centerRight, child: now),
              ),
              Expanded(child: slider),
              SizedBox(width: 48, child: end),
            ],
          ),
        );
      },
    );
  }
}
