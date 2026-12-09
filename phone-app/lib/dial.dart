import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui_parts.dart' show accent, dim;

/// Sony's 1/3-stop shutter speeds, slow to fast, written the way Tether Cam reports them.
const shutterSpeeds = [
  '30"', '25"', '20"', '15"', '13"', '10"', '8"', '6"', '5"', '4"', '3.2"', '2.5"', '2"', '1.6"', '1.3"', '1"', '0.8"',
  '0.6"', '0.5"', '0.4"', '1/3', '1/4', '1/5', '1/6', '1/8', '1/10', '1/13', '1/15', '1/20', '1/25', '1/30', '1/40',
  '1/50', '1/60', '1/80', '1/100', '1/125', '1/160', '1/200', '1/250', '1/320', '1/400', '1/500', '1/640', '1/800',
  '1/1000', '1/1250', '1/1600', '1/2000', '1/2500', '1/3200', '1/4000',
];

/// 1/3-stop f-numbers x10 (the camera reports aperture x100: F2.8 = 280).
const fNumbers10 = [10, 11, 12, 14, 16, 18, 20, 22, 25, 28, 32, 35, 40, 45, 50, 56, 63, 71, 80, 90, 100, 110, 130, 140, 160, 180, 200, 220, 250, 290, 320];

String fLabel(int f10) => f10 < 100 ? 'F${(f10 / 10).toStringAsFixed(1)}' : 'F${f10 ~/ 10}';

/// index of the f-number nearest to a raw (x100) aperture
int nearestF(int raw) {
  final f10 = raw / 10;
  var best = 0;
  for (var i = 1; i < fNumbers10.length; i++) {
    if ((fNumbers10[i] - f10).abs() < (fNumbers10[best] - f10).abs()) best = i;
  }
  return best;
}

/// A camera dial drawn as a scale: the values themselves, the current one big in the middle, the range at the ends.
/// Drag sideways to turn it (one value per [spacing] px, left = up), fling to spin several, tap a side to step once.
class ScaleDial extends StatefulWidget {
  final String title;
  final List<String> labels; // every value on the scale, in order
  final int index; // the value shown in the middle; -1 when it is not on the scale (then [fallback] is shown)
  final String fallback;
  final void Function(int dir) onStep;
  final double height, spacing;
  final String? resetLabel; // a one-tap way back to the default (ISO AUTO, ±0, AWB); hidden when null
  final VoidCallback? onReset;
  const ScaleDial({
    super.key,
    required this.title,
    required this.labels,
    required this.index,
    required this.fallback,
    required this.onStep,
    this.height = 64,
    this.spacing = 44,
    this.resetLabel,
    this.onReset,
  });

  @override
  State<ScaleDial> createState() => _ScaleDialState();
}

class _ScaleDialState extends State<ScaleDial> {
  double _drag = 0; // px dragged past the last notch

  void _update(double dx) {
    setState(() => _drag += dx);
    while (_drag.abs() >= widget.spacing / 2) {
      final dir = _drag < 0 ? 1 : -1; // dragging left brings the next value in from the right
      if (!_canStep(dir)) {
        setState(() => _drag = 0);
        return;
      }
      HapticFeedback.selectionClick();
      widget.onStep(dir);
      setState(() => _drag += dir * widget.spacing);
    }
  }

  bool _canStep(int dir) {
    if (widget.index < 0) return true;
    final t = widget.index + dir;
    return t >= 0 && t < widget.labels.length;
  }

  void _fling(double velocity) {
    setState(() => _drag = 0);
    final extra = (-velocity / 900).round().clamp(-12, 12);
    final dir = extra > 0 ? 1 : -1;
    for (var k = 0; k < extra.abs() && _canStep(dir); k++) {
      widget.onStep(dir);
    }
    if (extra != 0) HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final known = widget.index >= 0 && widget.labels.isNotEmpty;
    final range = widget.labels.length > 1 ? '${widget.labels.first}  ~  ${widget.labels.last}' : '';
    return LayoutBuilder(builder: (context, box) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => _update(d.delta.dx),
        onHorizontalDragEnd: (d) => _fling(d.velocity.pixelsPerSecond.dx),
        onTapUp: (d) {
          if (d.localPosition.dy < 24) return; // the title row (name, reset button, range) is not part of the dial
          final dir = d.localPosition.dx > box.maxWidth / 2 ? 1 : -1;
          if (!_canStep(dir)) return;
          HapticFeedback.selectionClick();
          widget.onStep(dir);
        },
        // the scale is drawn wider than the box: clipped here, it no longer spills past the card's edge
        child: ClipRect(child: SizedBox(
          height: widget.height,
          child: Stack(children: [
            // the scale goes underneath: drawn on top it took every touch, so the reset chip never got its tap
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(
                painter: _ScalePainter(
                  labels: known ? widget.labels : [widget.fallback],
                  index: known ? widget.index : 0,
                  shift: _drag,
                  spacing: widget.spacing,
                ),
              )),
            ),
            Positioned(
              left: 12,
              top: 4,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(widget.title, style: TextStyle(fontSize: 11, color: dim, fontWeight: FontWeight.w600)),
                if (widget.resetLabel != null) ...[
                  const SizedBox(width: 6),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      widget.onReset?.call();
                    },
                    child: Container(
                      // a finger-sized target around the small label
                      margin: const EdgeInsets.symmetric(vertical: 0),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: accent)),
                      child: Text(widget.resetLabel!, style: TextStyle(fontSize: 10, color: accent, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ]),
            ),
            if (range.isNotEmpty)
              Positioned(right: 12, top: 6, child: Text(range, style: const TextStyle(fontSize: 10, color: Color(0xff8e8e93)))),
          ]),
        )),
      );
    });
  }
}

class _ScalePainter extends CustomPainter {
  final List<String> labels;
  final int index;
  final double shift, spacing;
  _ScalePainter({required this.labels, required this.index, required this.shift, required this.spacing});

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.width / 2, baseY = size.height - 4;
    final tick = Paint()
      ..color = const Color(0xff5a5a5e)
      ..strokeWidth = 1.2;
    final span = (size.width / 2 / spacing).ceil() + 1;
    for (var k = -span; k <= span; k++) {
      final i = index + k;
      final x = mid + k * spacing + shift;
      // half-step ticks between values
      canvas.drawLine(Offset(x + spacing / 2, baseY - 5), Offset(x + spacing / 2, baseY), tick);
      if (i < 0 || i >= labels.length) continue;
      canvas.drawLine(Offset(x, baseY - 10), Offset(x, baseY), tick);
      final centre = k == 0;
      final fade = (1 - (k.abs() / (span + 0.5))).clamp(0.25, 1.0);
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(
            fontSize: centre ? 19 : 12,
            fontWeight: centre ? FontWeight.w600 : FontWeight.w400,
            color: centre ? accent : Color.fromRGBO(200, 200, 205, fade),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: centre ? spacing * 2.4 : spacing - 2);
      tp.paint(canvas, Offset(x - tp.width / 2, (centre ? baseY - 36 : baseY - 28)));
    }
    final mark = Path()
      ..moveTo(mid - 5, baseY)
      ..lineTo(mid + 5, baseY)
      ..lineTo(mid, baseY - 9)
      ..close();
    canvas.drawPath(mark, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_ScalePainter old) => old.index != index || old.shift != shift || old.labels != labels;
}
