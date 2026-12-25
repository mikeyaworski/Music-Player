import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/song.dart';
import 'theme.dart';

/// A heart that puts the song in the Liked playlist, or takes it out.
class LikeButton extends StatelessWidget {
  final Song song;
  final double size;

  /// Takes less room, for lists.
  final bool compact;
  const LikeButton(
    this.song, {
    super.key,
    this.size = 20,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.playlists,
      builder: (context, _) {
        final liked = app.playlists.isLiked(song);
        return IconButton(
          tooltip: liked ? 'Remove from Liked' : 'Like',
          iconSize: size,
          padding: compact ? EdgeInsets.zero : null,
          constraints: compact
              ? const BoxConstraints.tightFor(width: 36, height: 40)
              : null,
          color: liked ? Theme.of(context).colorScheme.primary : Grays.faint,
          onPressed: () =>
              app.tryEdit(() => app.playlists.setLiked([song], !liked)),
          icon: Icon(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          ),
        );
      },
    );
  }
}
