import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/play_queue.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import '../player.dart';
import 'dialogs.dart';
import 'theme.dart';

/// Playback controls along the bottom of the window.
class PlayerBar extends StatelessWidget {
  final bool wide;
  final void Function(String artist) onArtist;
  const PlayerBar({super.key, required this.wide, required this.onArtist});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), player = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, app.library]),
      builder: (context, _) {
        if (player.current == null && player.queue.queued.isEmpty) {
          return const SizedBox.shrink();
        }
        return wide ? _wide(context, app) : _narrow(context, player);
      },
    );
  }

  Widget _wide(BuildContext context, AppModel app) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
    child: Row(
      children: [
        Expanded(flex: 3, child: _Title(app.player, onArtist: onArtist)),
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
              width: 160,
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// A floating card on phones; tapping it opens the full controls.
  Widget _narrow(BuildContext context, PlayerController player) => Padding(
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
                    onArtist: (artist) {
                      Navigator.pop(context);
                      onArtist(artist);
                    },
                  ),
                  const SizedBox(height: 28),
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
  final void Function(String artist)? onArtist;
  const _Title(this.player, {this.large = false, this.onArtist});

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
          _Subtitle(song, large: large, onArtist: onArtist),
      ],
    );
    if (song == null) return title;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (d) => showSongMenu(context, d.globalPosition, song),
      // Touch and hold is a phone's right-click.
      onLongPressStart: platform.isPhone
          ? (d) => showSongMenu(context, d.globalPosition, song)
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: title,
      ),
    );
  }
}

/// The artist, which can be clicked, and the album.
class _Subtitle extends StatefulWidget {
  final Song song;
  final bool large;
  final void Function(String artist)? onArtist;
  const _Subtitle(this.song, {required this.large, required this.onArtist});
  @override
  State<_Subtitle> createState() => _SubtitleState();
}

class _SubtitleState extends State<_Subtitle> {
  late final _tap = TapGestureRecognizer()
    ..onTap = () => widget.onArtist?.call(widget.song.artist);
  bool _hover = false;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song, large = widget.large;
    final link = widget.onArtist != null && song.artist.isNotEmpty;
    return Text.rich(
      TextSpan(
        children: [
          if (link)
            TextSpan(
              text: song.artist,
              recognizer: _tap,
              mouseCursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              style: _hover
                  ? const TextStyle(
                      color: Colors.white,
                      decoration: TextDecoration.underline,
                      decorationColor: Colors.white,
                    )
                  : null,
            ),
          TextSpan(
            text: link
                ? song.subtitle.substring(song.artist.length)
                : song.subtitle,
          ),
        ],
      ),
      maxLines: large ? 2 : 1,
      textAlign: large ? TextAlign.center : null,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium!
          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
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
