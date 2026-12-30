import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/song.dart';
import '../platform.dart' as platform;
import 'theme.dart';

class QueuePage extends StatelessWidget {
  final ScrollController scroll;
  const QueuePage(this.scroll, {super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), player = app.controls;
    return ListenableBuilder(
      listenable: Listenable.merge([player, app.library]),
      builder: (context, _) {
        final queue = player.queue;
        if (!player.hasSong && queue.queued.isEmpty) {
          return const Center(
            child: Text('Play a song, or add some to the queue.'),
          );
        }
        return CustomScrollView(
          controller: scroll,
          slivers: [
            if (player.current case final song?) ...[
              _header(context, 'Now playing'),
              SliverToBoxAdapter(child: _Tile(path: song.path, current: true)),
            ],
            if (queue.queued.isNotEmpty) ...[
              _header(
                context,
                'Next in queue',
                action: TextButton(
                  onPressed: player.clearQueued,
                  child: const Text('Clear'),
                ),
              ),
              SliverReorderableList(
                itemCount: queue.queued.length,
                itemExtent: 56,
                itemBuilder: (_, i) => _Tile(
                  key: ValueKey('q$i'),
                  index: i,
                  path: queue.queued[i],
                  onPlay: () => player.jumpToQueued(i),
                  onRemove: () => player.removeQueued(i),
                ),
                onReorderItem: player.moveQueued,
              ),
            ],
            if (queue.upNextCount > 0) ...[
              _header(context, 'Next up'),
              SliverReorderableList(
                itemCount: queue.upNextCount,
                itemExtent: 56,
                itemBuilder: (_, i) => _Tile(
                  key: ValueKey('n$i'),
                  index: i,
                  path: queue.upNextAt(i),
                  onPlay: () => player.jumpToUpNext(i),
                  onRemove: () => player.removeUpNext(i),
                ),
                onReorderItem: player.moveUpNext,
              ),
            ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, String text, {Widget? action}) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: _margin + rowPadding.copyWith(top: 16, right: 8, bottom: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              ?action,
            ],
          ),
        ),
      );
}

/// As far from the sides as the rows of the other lists.
EdgeInsets get _margin =>
    EdgeInsets.symmetric(horizontal: platform.isPhone ? 8 : 12);

class _Tile extends StatelessWidget {
  final String path;
  final bool current;
  final int index;
  final VoidCallback? onPlay, onRemove;
  const _Tile({
    super.key,
    required this.path,
    this.current = false,
    this.index = 0,
    this.onPlay,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), song = app.library.find(path);
    // Whether another device has the song is for that one to say.
    final here = song != null || app.controls.elsewhere;
    return Padding(
      padding: _margin,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          dense: true,
          selected: current,
          enabled: here,
          title: Text(
            song?.title ?? baseTitle(path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            song?.subtitle ?? (here ? '' : 'Not on this device'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          // With a mouse, only the button plays, like in the song lists.
          onTap: platform.isPhone ? onPlay : null,
          leading: platform.isPhone || onPlay == null
              ? null
              : IconButton(
                  tooltip: 'Play ${song?.title ?? baseTitle(path)}',
                  onPressed: here ? onPlay : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                ),
          contentPadding: rowPadding.copyWith(right: 8),
          trailing: onRemove == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Remove',
                      onPressed: onRemove,
                      icon: const Icon(Icons.close, size: 20),
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      child: const MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_handle, size: 20),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
