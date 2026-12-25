import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/song.dart';
import 'theme.dart';

/// A heart that puts the song in the Liked playlist, or takes it out.
class LikeButton extends StatelessWidget {
  final Song song;
  final double size;
  const LikeButton(this.song, {super.key, this.size = 20});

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
