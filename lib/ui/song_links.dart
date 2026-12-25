import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/song.dart';

/// A song's artist, album or both. Each one is a link to its songs, only as
/// big as its text.
class SongLinks extends StatefulWidget {
  final Song song;
  final bool artist, album;

  /// Gets what to search for. Without it, nothing can be clicked.
  final void Function(String query)? onSearch;

  /// For clicks with Ctrl or Shift, which select in a list.
  final VoidCallback? onSelect;
  final TextStyle style;
  final int maxLines;
  final TextAlign? textAlign;
  const SongLinks(
    this.song, {
    super.key,
    this.artist = true,
    this.album = true,
    required this.onSearch,
    this.onSelect,
    required this.style,
    this.maxLines = 1,
    this.textAlign,
  });

  @override
  State<SongLinks> createState() => _SongLinksState();
}

class _SongLinksState extends State<SongLinks> {
  late final _artist = _Link(
    () => _open(SongSearch.forArtist(widget.song.artist)),
    _changed,
  );
  late final _album = _Link(
    () => _open(SongSearch.forAlbum(widget.song.album)),
    _changed,
  );

  void _changed() {
    if (mounted) setState(() {});
  }

  void _open(String query) {
    final keys = HardwareKeyboard.instance, select = widget.onSelect;
    if (select != null &&
        (keys.isControlPressed || keys.isShiftPressed || keys.isMetaPressed)) {
      return select();
    }
    widget.onSearch?.call(query);
  }

  @override
  void dispose() {
    _artist.tap.dispose();
    _album.tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget, on = w.onSearch != null;
    final artist = w.artist ? w.song.artist : '';
    final album = w.album ? w.song.album : '';
    return Text.rich(
      TextSpan(
        children: [
          if (artist.isNotEmpty) _artist.span(artist, on),
          if (artist.isNotEmpty && album.isNotEmpty)
            const TextSpan(text: ' · '),
          if (album.isNotEmpty) _album.span(album, on),
        ],
      ),
      maxLines: w.maxLines,
      textAlign: w.textAlign,
      overflow: TextOverflow.ellipsis,
      style: w.style,
    );
  }
}

/// Kept between builds: a span with new callbacks would count as another one
/// that the mouse has just entered, and so be built again without end.
class _Link {
  final VoidCallback onChanged;
  final TapGestureRecognizer tap;
  bool hover = false;
  _Link(VoidCallback onTap, this.onChanged)
    : tap = TapGestureRecognizer()..onTap = onTap;

  void _enter(PointerEnterEvent _) => _set(true);
  void _exit(PointerExitEvent _) => _set(false);
  void _set(bool on) {
    if (hover == on) return;
    hover = on;
    onChanged();
  }

  TextSpan span(String text, bool on) => !on
      ? TextSpan(text: text)
      : TextSpan(
          text: text,
          recognizer: tap,
          mouseCursor: SystemMouseCursors.click,
          onEnter: _enter,
          onExit: _exit,
          style: hover
              ? const TextStyle(
                  color: Colors.white,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.white,
                )
              : null,
        );
}
