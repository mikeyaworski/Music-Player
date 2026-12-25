import 'package:material_ui/material_ui.dart';

/// Something in a scrolling list that a mouse can drag. The list scrolls along
/// when the drag nears its edge.
class DragItem<T extends Object> extends StatefulWidget {
  final T data;
  final String label;
  final Widget child;
  const DragItem({
    super.key,
    required this.data,
    required this.label,
    required this.child,
  });

  @override
  State<DragItem<T>> createState() => _DragItemState<T>();
}

class _DragItemState<T extends Object> extends State<DragItem<T>>
    with AutomaticKeepAliveClientMixin {
  EdgeDraggingAutoScroller? _scroller;
  bool _dragging = false;

  /// Lists throw away rows that scroll out of view, which would also cut off
  /// the updates of a drag that started there.
  @override
  bool get wantKeepAlive => _dragging;

  void _setDragging(bool on) {
    _dragging = on;
    updateKeepAlive();
    if (!on) _scroller?.stopAutoScroll();
  }

  void _move(DragUpdateDetails d) {
    final list = Scrollable.maybeOf(context);
    if (list == null) return;
    if (_scroller?.scrollable != list) {
      _scroller = EdgeDraggingAutoScroller(list, velocityScalar: 20);
    }
    _scroller!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: d.globalPosition, width: 1, height: 60),
    );
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Draggable<T>(
      data: widget.data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _Label(widget.label),
      onDragStarted: () => _setDragging(true),
      onDragUpdate: _move,
      onDragEnd: (_) => _setDragging(false),
      child: widget.child,
    );
  }
}

/// Draws a line at the [top] or [bottom] of [child], where a drag would land.
class DropLine extends StatelessWidget {
  final bool top, bottom;
  final Widget child;
  const DropLine({
    super.key,
    required this.top,
    required this.bottom,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _LinePainter(
      top,
      bottom,
      Theme.of(context).colorScheme.primary,
    ),
    child: child,
  );
}

class _LinePainter extends CustomPainter {
  final bool top, bottom;
  final Color color;
  _LinePainter(this.top, this.bottom, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    for (final y in [if (top) 0.0, if (bottom) size.height - 2]) {
      canvas.drawRect(
        Rect.fromLTWH(12, y, size.width - 24, 2),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.top != top || old.bottom != bottom || old.color != color;
}

/// True if [at] is in the lower half of the widget that [context] belongs to.
bool inLowerHalf(BuildContext context, Offset at) {
  final box = context.findRenderObject()! as RenderBox;
  return box.globalToLocal(at).dy >= box.size.height / 2;
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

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
