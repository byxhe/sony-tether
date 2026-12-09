import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui_parts.dart' show accent;

/// A photo grid you select from by sliding a finger, like the phone's gallery but without the long press:
/// a sideways swipe over the shots starts selecting at once (and turns selection mode on), then the finger may go
/// anywhere, up and down included, and every shot between the first and the one under the finger takes the first
/// one's new state. Near the top or bottom edge the grid scrolls by itself. An up-down swipe still scrolls; a long
/// press works too. In selection mode a tap toggles one shot; otherwise it calls [onOpen].
class SelectGrid extends StatefulWidget {
  final int itemCount;
  final int columns;
  final String Function(int i) keyOf;
  final bool Function(int i)? selectable;
  final Set<String> selected; // changed in place
  final bool selecting;
  final ValueChanged<bool> onSelecting;
  final VoidCallback onChanged; // the selection changed
  final void Function(int i) onOpen;
  final Widget Function(BuildContext context, int i) tile;

  const SelectGrid({
    super.key,
    required this.itemCount,
    required this.columns,
    required this.keyOf,
    this.selectable,
    required this.selected,
    required this.selecting,
    required this.onSelecting,
    required this.onChanged,
    required this.onOpen,
    required this.tile,
  });

  @override
  State<SelectGrid> createState() => _SelectGridState();
}

class _SelectGridState extends State<SelectGrid> {
  static const _gap = 2.0, _edge = 56.0;
  final ScrollController _scroll = ScrollController();
  int? _from;
  Set<String> _base = {};
  bool _adds = true;
  Offset? _at;
  Timer? _edgeTimer;
  Size _box = Size.zero;

  @override
  void dispose() {
    _edgeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool _can(int i) => widget.selectable?.call(i) ?? true;

  /// the shot under a point (same geometry as the delegate: [_gap] padding and gaps)
  int? _indexAt(Offset p) {
    if (widget.itemCount == 0) return null;
    final cols = widget.columns;
    final pitch = (_box.width - 2 * _gap - (cols - 1) * _gap) / cols + _gap;
    final col = ((p.dx - _gap) / pitch).floor().clamp(0, cols - 1);
    final row = ((p.dy - _gap + _scroll.offset) / pitch).floor();
    if (row < 0) return 0;
    return (row * cols + col).clamp(0, widget.itemCount - 1);
  }

  void _start(Offset p) {
    final i = _indexAt(p);
    if (i == null) return;
    HapticFeedback.selectionClick();
    if (!widget.selecting) widget.onSelecting(true);
    _from = i;
    _base = Set.of(widget.selected);
    _adds = !widget.selected.contains(widget.keyOf(i));
    _at = p;
    _apply(i);
  }

  void _apply(int i) {
    final from = _from;
    if (from == null || widget.itemCount == 0) return;
    final last = widget.itemCount - 1;
    final lo = (from < i ? from : i).clamp(0, last), hi = (from < i ? i : from).clamp(0, last);
    final next = Set.of(_base);
    for (var k = lo; k <= hi; k++) {
      if (!_can(k)) continue;
      _adds ? next.add(widget.keyOf(k)) : next.remove(widget.keyOf(k));
    }
    if (next.length != widget.selected.length || !next.containsAll(widget.selected)) {
      HapticFeedback.selectionClick();
      widget.selected
        ..clear()
        ..addAll(next);
      widget.onChanged();
    }
  }

  void _move(Offset p) {
    _at = p;
    final i = _indexAt(p);
    if (i != null) _apply(i);
    final dir = p.dy < _edge ? -1 : (p.dy > _box.height - _edge ? 1 : 0);
    if (dir == 0) {
      _edgeTimer?.cancel();
      _edgeTimer = null;
    } else {
      _edgeTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        final at = _at;
        if (at == null || !_scroll.hasClients) return;
        final d = at.dy < _edge ? -1 : (at.dy > _box.height - _edge ? 1 : 0);
        final to = (_scroll.offset + d * 14).clamp(0.0, _scroll.position.maxScrollExtent);
        if (d == 0 || to == _scroll.offset) return;
        _scroll.jumpTo(to);
        final k = _indexAt(at);
        if (k != null) _apply(k);
      });
    }
  }

  void _end() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
    _from = null;
    _at = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      _box = Size(box.maxWidth, box.maxHeight);
      return GestureDetector(
        dragStartBehavior: DragStartBehavior.down, // the selection starts on the shot first touched, not where the swipe was recognised
        // sideways: select (no long press needed); up-down stays with the grid's scrolling
        onHorizontalDragStart: (d) => _start(d.localPosition),
        onHorizontalDragUpdate: (d) => _move(d.localPosition),
        onHorizontalDragEnd: (_) => _end(),
        onHorizontalDragCancel: _end,
        onLongPressStart: (d) => _start(d.localPosition),
        onLongPressMoveUpdate: (d) => _move(d.localPosition),
        onLongPressEnd: (_) => _end(),
        child: GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.all(_gap),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: widget.columns, mainAxisSpacing: _gap, crossAxisSpacing: _gap),
          itemCount: widget.itemCount,
          itemBuilder: (context, i) {
            final key = widget.keyOf(i);
            final on = widget.selected.contains(key);
            final can = _can(i);
            return GestureDetector(
              onTap: () {
                if (!widget.selecting) return widget.onOpen(i);
                if (!can) return;
                on ? widget.selected.remove(key) : widget.selected.add(key);
                widget.onChanged();
              },
              child: Stack(fit: StackFit.expand, children: [
                widget.tile(context, i),
                if (widget.selecting)
                  Positioned.fill(
                    child: Container(
                      color: on ? accent.withValues(alpha: 0.25) : (can ? Colors.transparent : Colors.black54),
                      alignment: Alignment.topRight,
                      padding: const EdgeInsets.all(4),
                      child: can ? Icon(on ? Icons.check_circle : Icons.radio_button_unchecked, size: 20, color: on ? accent : Colors.white70) : null,
                    ),
                  ),
              ]),
            );
          },
        ),
      );
    });
  }
}
