import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Something in a scrolling list that a mouse can drag. The list scrolls along
/// when the drag nears its edge: faster the further it goes, also beyond the
/// list, and the longer it stays there.
class DragItem<T extends Object> extends StatefulWidget {
  final T data;
  final String label;
  final Widget child;

  /// Called with where the mouse is, also when the list moved beneath it.
  final void Function(Offset at)? onMove;

  /// Called at the end; [accepted] if it was dropped on a [DragTarget].
  final void Function(bool accepted)? onEnd;
  const DragItem({
    super.key,
    required this.data,
    required this.label,
    required this.child,
    this.onMove,
    this.onEnd,
  });

  @override
  State<DragItem<T>> createState() => _DragItemState<T>();
}

class _DragItemState<T extends Object> extends State<DragItem<T>>
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  double _held = 0; // Seconds spent scrolling in this direction.
  Offset _at = Offset.zero;
  bool _dragging = false;

  /// Lists throw away rows that scroll out of view, which would also cut off
  /// the updates of a drag that started there.
  @override
  bool get wantKeepAlive => _dragging;

  void _start() {
    _dragging = true;
    updateKeepAlive();
  }

  void _end(DraggableDetails d) {
    _dragging = false;
    _ticker.stop();
    updateKeepAlive();
    widget.onEnd?.call(d.wasAccepted);
  }

  void _move(DragUpdateDetails d) {
    _at = d.globalPosition;
    widget.onMove?.call(_at);
    if (!_ticker.isActive && _speed() != 0) {
      _last = Duration.zero;
      _held = 0;
      _ticker.start();
    }
  }

  /// In pixels per second; negative is up.
  double _speed() {
    final box = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox) return 0;
    final at = box.globalToLocal(_at);
    if (at.dx < 0 || at.dx > box.size.width) return 0;
    const zone = 50.0; // Starts this far inside the list.
    final up = zone - at.dy, down = at.dy - (box.size.height - zone);
    final depth = max(up, down);
    if (depth <= 0) return 0;
    final t = min(depth / 200, 1.0);
    final speed = (120 + 3400 * t * t) * (1 + min(_held, 2));
    return up > down ? -speed : speed;
  }

  void _tick(Duration now) {
    final speed = _speed();
    final position = Scrollable.maybeOf(context)?.position;
    if (speed == 0 || position == null) return _ticker.stop();
    // A slow frame shouldn't make the list leap.
    final s = min((now - _last).inMicroseconds / 1e6, 0.05);
    _last = now;
    _held += s;
    final to = (position.pixels + speed * s).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == position.pixels) return;
    position.jumpTo(to);
    widget.onMove?.call(_at);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Draggable<T>(
      data: widget.data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _Label(widget.label),
      onDragStarted: _start,
      onDragUpdate: _move,
      onDragEnd: _end,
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

/// Starts dragging a row of a reorderable list as soon as it is touched. The
/// usual listener waits for a movement, by which time holding still would have
/// opened the row's menu.
class DragHandle extends ReorderableDragStartListener {
  const DragHandle({super.key, required super.index, required super.child});

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      DelayedMultiDragGestureRecognizer(delay: Duration.zero, debugOwner: this);
}
