import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'dial.dart';

export 'app_theme.dart';

// the current theme's colours (app_theme.dart): no longer constants, as the theme can change
Color get panelBg => appTheme.value.panelBg;
Color get cardBg => appTheme.value.cardBg;
Color get accent => appTheme.value.accent;
Color get dim => appTheme.value.dim;

/// Capture One style camera card: mode, shutter, compensation, ISO, aperture. Tap a value to pick it, then step it
/// with the arrows underneath.
class CameraCard extends StatefulWidget {
  final Map<String, dynamic>? state;
  /// sends an exposure op; answers the camera's new state (null on failure)
  final Future<Map<String, dynamic>?> Function(String op) onOp;
  final String model;
  final bool compact; // one slim row of values (portrait screens), instead of the Capture One style card
  final bool multiStep; // the camera takes "ss+5" (Tether Cam 0.7.3+); older ones one notch per op
  final bool twoRows; // compact, narrow: the values in two rows (mode, shutter, aperture / ISO, EV, WB)
  const CameraCard(
      {super.key,
      required this.state,
      required this.onOp,
      required this.model,
      this.compact = false,
      this.multiStep = false,
      this.twoRows = false});

  @override
  State<CameraCard> createState() => _CameraCardState();
}

class _CameraCardState extends State<CameraCard> {
  String _sel = 'ss';
  // The dial moves on the screen at once; the camera follows. [_target] is where the user turned it to (an index on
  // the scale of [_sel]); one op is in flight at a time, each one asking for the whole remaining way.
  int? _target;
  bool _sending = false;
  final Map<String, int> _sign = {'ss': 1, 'ap': 1}; // does "+" move ss / ap up the scale? learned from the camera

  void _turn(int dir) {
    final s = widget.state;
    if (s == null || _locked.contains(_sel)) return;
    final m = _model(_sel, s);
    if (m.labels.isEmpty) return;
    if (m.index < 0) {
      // not on our scale (an odd value): step blindly, one notch per turn
      final op = _blindOp(dir);
      if (op != null) widget.onOp(op);
      return;
    }
    final base = _target ?? m.index;
    final t = (base + dir).clamp(0, m.labels.length - 1);
    if (t == base) return;
    setState(() => _target = t);
    if (!_sending) _pump();
  }

  Future<void> _resetTo(String op) async {
    setState(() => _target = null);
    await widget.onOp(op);
  }

  String? _blindOp(int dir) => switch (_sel) {
        'ss' => dir * _sign['ss']! > 0 ? 'ss+' : 'ss-',
        'ap' => dir * _sign['ap']! > 0 ? 'ap+' : 'ap-',
        _ => null,
      };

  Future<void> _pump() async {
    _sending = true;
    final sel = _sel;
    // gather the first notches of a drag into one op
    await Future<void>.delayed(const Duration(milliseconds: 60));
    var cur = widget.state; // the newest state: the op's answer, not a rebuild that may not have happened yet
    var guard = 0;
    while (mounted && _target != null && sel == _sel && cur != null && guard++ < 8) {
      final m = _model(sel, cur);
      if (m.index < 0 || _target == m.index) break;
      final delta = _target! - m.index;
      final String op;
      if (sel == 'ss' || sel == 'ap') {
        final n = widget.multiStep ? delta.abs() : 1;
        op = '$sel${delta * _sign[sel]! > 0 ? '+' : '-'}${n > 1 ? n : ''}';
      } else {
        op = m.opFor(_target!);
      }
      final before = m.index;
      final next = await widget.onOp(op);
      if (next == null) break;
      final after = _model(sel, next).index;
      cur = next;
      if (after < 0 || after == before) break; // at the end of what the camera allows
      if ((sel == 'ss' || sel == 'ap') && (after - before).sign != delta.sign) _sign[sel] = -_sign[sel]!; // learned
    }
    _sending = false;
    if (mounted) setState(() => _target = null);
  }

  /// the scale for one setting: its values, where the camera is on it, and the op that sets index [t] directly
  ({List<String> labels, int index, String Function(int t) opFor}) _model(String sel, Map<String, dynamic> s) {
    switch (sel) {
      case 'ss':
        var lo = 0, hi = shutterSpeeds.length - 1;
        final mn = shutterSpeeds.indexOf('${s['ssMin']}'), mx = shutterSpeeds.indexOf('${s['ssMax']}');
        if (mn >= 0 && mx >= 0) {
          lo = mn < mx ? mn : mx;
          hi = mn < mx ? mx : mn;
        }
        final labels = shutterSpeeds.sublist(lo, hi + 1);
        return (labels: labels, index: labels.indexOf('${s['shutter']}'), opFor: (t) => '');
      case 'ap':
        var lo = 0, hi = fNumbers10.length - 1;
        final a = (s['apMin'] as num?)?.toInt(), b = (s['apMax'] as num?)?.toInt();
        if (a != null && b != null && a > 0 && b > 0) {
          final x = nearestF(a), y = nearestF(b);
          lo = x < y ? x : y;
          hi = x < y ? y : x;
        }
        final raw = (s['aperture'] as num?)?.toInt() ?? 0;
        final labels = [for (var i = lo; i <= hi; i++) fLabel(fNumbers10[i])];
        return (labels: labels, index: raw > 0 ? nearestF(raw) - lo : -1, opFor: (t) => '');
      case 'iso':
        final list = (s['isoList'] as List? ?? const []).cast<num>().map((e) => e.toInt()).toList();
        final iso = (s['iso'] as num?)?.toInt() ?? 0;
        return (
          labels: [for (final v in list) v == 0 ? 'Auto' : '$v'],
          index: list.indexOf(iso),
          opFor: (t) => 'iso=${list[t]}',
        );
      case 'ev':
        final lo = (s['evMin'] as num?)?.toInt() ?? 0, hi = (s['evMax'] as num?)?.toInt() ?? 0;
        final step = (s['evStep'] as num?)?.toDouble() ?? 0;
        final ev = (s['ev'] as num?)?.toInt() ?? 0;
        return (
          labels: [for (var v = lo; v <= hi; v++) evText(v * step)],
          index: ev - lo,
          opFor: (t) => 'ev=${lo + t}',
        );
      default:
        final list = (s['wbList'] as List? ?? const []).cast<String>();
        return (labels: [for (final w in list) wbName(w)], index: list.indexOf('${s['wb']}'), opFor: (t) => 'wb=${list[t]}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final blank = st == null || (st['error'] != null && st['aperture'] == null);
    if (blank && !widget.compact) {
      return _card(SizedBox(
        height: 120,
        child: Center(child: Text('카메라와 연결되면 보여요', style: TextStyle(color: dim))),
      ));
    }
    // compact and not connected: the same boxes with dashes, so nothing around it moves when the camera comes
    final Map<String, dynamic> s = blank ? const {} : st;
    String b(String text) => blank ? '—' : text;
    final iso = (s['iso'] as num?)?.toInt() ?? 0;
    final ev = (s['ev'] as num?)?.toInt() ?? 0;
    final evStep = (s['evStep'] as num?)?.toDouble() ?? 0;
    final wb = '${s['wb']}';

    // what the mode dial leaves to the user: A sets aperture only, S shutter only, M both, P / auto neither
    final scene = '${s['scene']}';
    final canSs = scene == 'manual-exposure' || scene == 'shutter-speed';
    final canAp = scene == 'manual-exposure' || scene == 'aperture-priority';
    _locked = {if (!canSs) 'ss', if (!canAp) 'ap'};
    if (_locked.contains(_sel)) _sel = canAp && !canSs ? 'ap' : (canSs ? 'ss' : 'ev');

    final selectedLabel = switch (_sel) { 'ss' => '셔터', 'ap' => '조리개', 'iso' => 'ISO', 'ev' => '노출 보정', _ => 'WB' };
    final selectedValue = blank ? '—' : switch (_sel) {
      'ss' => '${s['shutter']}',
      'ap' => aperture(s['aperture']),
      'iso' => iso == 0 ? 'Auto' : '$iso',
      'ev' => evText(ev * evStep),
      _ => wbName(wb),
    };


    // one tap back to the default, shown only when the value is off it
    final wbAuto = (s['wbList'] as List? ?? const []).contains('auto');
    final (String, String)? reset = switch (_sel) {
      'iso' when ((s['iso'] as num?)?.toInt() ?? 0) != 0 && ((s['isoList'] as List? ?? const []).contains(0)) => ('AUTO', 'iso=0'),
      'ev' when ((s['ev'] as num?)?.toInt() ?? 0) != 0 => ('±0', 'ev=0'),
      'wb' when '${s['wb']}' != 'auto' && wbAuto => ('AWB', 'wb=auto'),
      _ => null,
    };
    final m = _model(_sel, s);
    final dial = _card(ScaleDial(
      title: selectedLabel,
      labels: blank ? const [] : m.labels,
      index: blank ? -1 : _target ?? m.index,
      fallback: selectedValue,
      onStep: _turn,
      height: widget.compact ? 58 : 70,
      resetLabel: reset?.$1,
      onReset: reset == null ? null : () => _resetTo(reset.$2),
    ));
    if (widget.compact) {
      Widget cell(String key, String label, String text) {
        final locked = _locked.contains(key);
        final on = _sel == key && !locked;
        return Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => key == 'wb' ? setState(() => _sel = 'wb') : _tapValue(key),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // one line, shrunk if need be: narrow, it used to break a label into single letters ("셔/터")
              FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, style: TextStyle(fontSize: 10, color: on ? accent : dim))),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(text,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: on ? accent : (locked ? const Color(0xff6e6e73) : Colors.white))),
              ),
            ]),
          ),
        );
      }

      // "AUTO" (or a scene mode) is wider than a letter: shrunk to fit, it used to overflow the 52 px box
      final mode = SizedBox(
          width: 52,
          child: Center(
              child: blank
                  ? Text('—', style: TextStyle(fontSize: 22, color: dim, fontWeight: FontWeight.w300))
                  : FittedBox(fit: BoxFit.scaleDown, child: _modeMenu('${s['scene']}', (s['sceneList'] as List? ?? const []).cast<String>(), size: 22))));
      final ss = cell('ss', '셔터', b('${s['shutter']}')), ap = cell('ap', '조리개', b(aperture(s['aperture'])));
      final isoC = cell('iso', 'ISO', b(iso == 0 ? 'Auto' : '$iso')),
          evC = cell('ev', '노출', b(evText(ev * evStep))),
          wbC = cell('wb', 'WB', b(wbName(wb)));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _card(Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: widget.twoRows
              ? Column(children: [
                  Row(children: [mode, ss, ap]),
                  const SizedBox(height: 6),
                  Row(children: [const SizedBox(width: 52), evC, isoC, wbC]),
                ])
              : Row(children: [mode, ss, ap, evC, isoC, wbC]), // the camera's own order: shutter, F, EV, ISO
        )),
        const SizedBox(height: 6),
        dial,
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          flex: 3,
          child: _card(Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Column(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _modeMenu('${s['scene']}', (s['sceneList'] as List? ?? const []).cast<String>()),
                const Spacer(),
                _value('ss', '${s['shutter']}', 30),
              ]),
              Row(children: [
                const SizedBox(width: 40),
                _value('ev', evText(ev * evStep), 17),
                const Spacer(),
              ]),
              const SizedBox(height: 4),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                _value('iso', iso == 0 ? 'Auto' : '$iso', 28, prefix: 'ISO'),
                const Spacer(),
                _value('ap', aperture(s['aperture']).replaceFirst('F', ''), 28, prefix: 'f'),
              ]),
            ]),
          )),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: GestureDetector(
            onTap: () => setState(() => _sel = 'wb'),
            child: _card(Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('WB', style: TextStyle(color: _sel == 'wb' ? accent : dim, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(wbName(wb), style: TextStyle(fontSize: 17, color: _sel == 'wb' ? accent : Colors.white)),
                const SizedBox(height: 14),
                Text(widget.model, style: TextStyle(color: dim, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            )),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      dial,
    ]);
  }

  /// the exposure mode letter; tap for P / A / S / M (the camera's mode dial may refuse)
  Widget _modeMenu(String scene, List<String> list, {double size = 30}) {
    const order = ['program-auto', 'aperture-priority', 'shutter-speed', 'manual-exposure'];
    final choices = [for (final m in order) if (list.isEmpty || list.contains(m)) m];
    return PopupMenuButton<String>(
      tooltip: '촬영 모드',
      onSelected: (m) => widget.onOp('scene=$m'),
      itemBuilder: (_) => [
        for (final m in choices)
          PopupMenuItem(value: m, child: Text('${mode(m)}   ${modeName(m)}', style: TextStyle(color: m == scene ? accent : null))),
      ],
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(mode(scene), style: TextStyle(fontSize: size, color: dim, fontWeight: FontWeight.w300)),
        Icon(Icons.arrow_drop_down, size: 18, color: dim),
      ]),
    );
  }

  static String modeName(String scene) => switch (scene) {
        'manual-exposure' => '수동',
        'aperture-priority' => '조리개 우선',
        'shutter-speed' => '셔터 우선',
        'program-auto' => '프로그램',
        _ => scene,
      };

  Set<String> _locked = {};

  /// pick a value for the dial, or say why the mode dial keeps it from the user
  void _tapValue(String key) {
    if (!_locked.contains(key)) {
      setState(() {
        _sel = key;
        _target = null;
      });
      return;
    }
    final m = mode('${widget.state?['scene']}');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text('$m 모드에서는 ${key == 'ss' ? '셔터 속도' : '조리개'}를 카메라가 정해요'
            '${m == 'M' ? '' : ' · 모드 다이얼을 ${key == 'ss' ? 'S나 M' : 'A나 M'}으로 바꾸면 조절할 수 있어요'}'),
      ));
  }

  Widget _value(String key, String text, double size, {String? prefix}) {
    final locked = _locked.contains(key);
    final on = _sel == key && !locked;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _tapValue(key),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (prefix != null)
            Padding(
              padding: const EdgeInsets.only(right: 3, bottom: 4),
              child: Text(prefix, style: TextStyle(fontSize: 13, color: on ? accent : dim, fontStyle: FontStyle.italic)),
            ),
          Text(text,
              style: TextStyle(
                  fontSize: size, fontWeight: FontWeight.w300, height: 1.1,
                  color: on ? accent : (locked ? const Color(0xff6e6e73) : Colors.white))),
        ]),
      ),
    );
  }

  static Widget _card(Widget child) => appTheme.value.glass
      ? surface(child: child)
      : Container(decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)), child: child);

  static String mode(String scene) => switch (scene) {
        'manual-exposure' => 'M',
        'aperture-priority' => 'A',
        'shutter-speed' => 'S',
        'program-auto' => 'P',
        _ => 'AUTO',
      };

  static String aperture(dynamic raw) {
    final v = (raw as num?)?.toInt() ?? 0;
    if (v <= 0) return 'F--';
    final f = v >= 100 ? v / 100 : v / 10;
    return 'F${f.toStringAsFixed(f < 10 ? 1 : 0)}';
  }

  static String evText(double v) => v.abs() < 0.05 ? '±0.0' : '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}';

  static String wbName(String w) => switch (w) {
        'auto' => 'Auto',
        'daylight' => '태양광',
        'cloudy-daylight' => '흐림',
        'shade' => '그늘',
        'incandescent' => '백열등',
        'fluorescent' => '형광등',
        'flash' => '플래시',
        _ => w,
      };
}

/// A camera-dial ruler: drag sideways to turn it, one notch (and one haptic tick) per [notch] px; dragging left
/// turns it up, as the next value comes in from the right. Tapping either side steps once.
class DialStrip extends StatefulWidget {
  final String label, value;
  final String? prev, next;
  final void Function(int dir) onStep;
  final double notch, height;
  const DialStrip(
      {super.key, required this.label, required this.value, this.prev, this.next, required this.onStep, this.notch = 26, this.height = 70});

  @override
  State<DialStrip> createState() => _DialStripState();
}

class _DialStripState extends State<DialStrip> {
  double _acc = 0; // drag not yet turned into notches
  double _shift = 0; // ruler offset shown while dragging

  void _drag(double dx) {
    _acc += dx;
    setState(() => _shift += dx);
    while (_acc.abs() >= widget.notch) {
      final dir = _acc < 0 ? 1 : -1;
      _acc += dir * widget.notch;
      HapticFeedback.selectionClick();
      widget.onStep(dir);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => _drag(d.delta.dx),
          onHorizontalDragEnd: (_) => setState(() {
            _acc = 0;
            _shift = 0;
          }),
          onTapUp: (d) {
            final dir = d.localPosition.dx > box.maxWidth / 2 ? 1 : -1;
            HapticFeedback.selectionClick();
            widget.onStep(dir);
          },
          child: SizedBox(
            height: widget.height,
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _RulerPainter(_shift, widget.notch))),
              Positioned(
                left: 12,
                top: 8,
                child: Text(widget.label, style: TextStyle(fontSize: 11, color: dim, fontWeight: FontWeight.w600)),
              ),
              Align(
                alignment: const Alignment(0, 0.2),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  SizedBox(
                    width: 64,
                    child: Text(widget.prev ?? '', textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 13, color: Color(0xff77777c))),
                  ),
                  const SizedBox(width: 14),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(widget.value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w400, color: accent)),
                    ),
                  ),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 64,
                    child: Text(widget.next ?? '', textAlign: TextAlign.left, maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 13, color: Color(0xff77777c))),
                  ),
                ]),
              ),
            ]),
          ),
        );
      });
}

/// the ruler ticks along the bottom, sliding with the drag, and the fixed orange index mark in the middle
class _RulerPainter extends CustomPainter {
  final double shift, notch;
  _RulerPainter(this.shift, this.notch);

  @override
  void paint(Canvas canvas, Size size) {
    final tick = Paint()
      ..color = const Color(0xff5a5a5e)
      ..strokeWidth = 1.2;
    final step = notch / 2;
    final off = shift % step;
    var i = 0;
    for (double x = off - step; x < size.width + step; x += step, i++) {
      final big = ((x - shift) / step).round() % 2 == 0;
      canvas.drawLine(Offset(x, size.height - (big ? 14 : 8)), Offset(x, size.height - 2), tick);
    }
    final mid = size.width / 2;
    final mark = Path()
      ..moveTo(mid - 5, size.height - 2)
      ..lineTo(mid + 5, size.height - 2)
      ..lineTo(mid, size.height - 12)
      ..close();
    canvas.drawPath(mark, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_RulerPainter old) => old.shift != shift;
}

/// Five stars; tapping the current rating clears it.
class StarRating extends StatelessWidget {
  final int rating;
  final ValueChanged<int> onChanged;
  final double size;
  const StarRating({super.key, required this.rating, required this.onChanged, this.size = 26});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(i == rating ? 0 : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(i <= rating ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: size, color: i <= rating ? const Color(0xffffcc00) : Colors.white54),
            ),
          ),
      ]);
}

/// The big round shutter: a light disc inside a ring. It sinks while pressed, and while [busy] (the shot is on its
/// way) an orange arc runs round the ring, so a press is never in doubt despite the camera's delay.
class ShutterButton extends StatefulWidget {
  final VoidCallback? onTap;
  final bool busy;
  final double size;
  const ShutterButton({super.key, this.onTap, this.busy = false, this.size = 78});

  @override
  State<ShutterButton> createState() => _ShutterButtonState();
}

class _ShutterButtonState extends State<ShutterButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.35,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: enabled
            ? (_) {
                setState(() => _down = false);
                widget.onTap!();
              }
            : null,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(alignment: Alignment.center, children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color: widget.busy ? accent : (appTheme.value.whiteShutter ? Colors.white : const Color(0xffbdbdbd)), width: 3),
              ),
            ),
            if (widget.busy)
              SizedBox(
                width: widget.size,
                height: widget.size,
                child: const CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
              ),
            AnimatedScale(
              scale: _down ? 0.82 : 1,
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOut,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: widget.size - 16,
                height: widget.size - 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _down
                      ? (appTheme.value.whiteShutter ? const Color(0xffd6d6d6) : Colors.white)
                      : (widget.busy ? const Color(0xffa8a8a8) : (appTheme.value.whiteShutter ? Colors.white : const Color(0xffd6d6d6))),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A smaller ringed round button (live view, modes, review).
class RoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;
  final String tooltip;
  const RoundButton({super.key, required this.icon, required this.tooltip, this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Opacity(
          opacity: onTap == null ? 0.35 : 1,
          child: GestureDetector(
            onTap: onTap,
            child: appTheme.value.glass
                ? surface(
                    circle: true,
                    selected: active,
                    width: 50,
                    height: 50,
                    child: Icon(icon, size: 22, color: active ? accent : Colors.white),
                  )
                : Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active ? accent.withValues(alpha: 0.18) : cardBg,
                      border: Border.all(color: active ? accent : const Color(0xff5a5a5e), width: 2),
                    ),
                    child: Icon(icon, size: 22, color: active ? accent : Colors.white),
                  ),
          ),
        ),
      );
}

/// A collapsible panel section with a "∨ Title" header, like Capture One's tool tabs.
class Section extends StatefulWidget {
  final String title;
  final Widget child;
  final bool initiallyOpen;
  const Section({super.key, required this.title, required this.child, this.initiallyOpen = true});

  @override
  State<Section> createState() => _SectionState();
}

class _SectionState extends State<Section> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 20, color: dim),
              const SizedBox(width: 6),
              Text(widget.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        if (_open) Padding(padding: const EdgeInsets.only(bottom: 12), child: widget.child),
        const Divider(height: 1, color: Color(0xff333336)),
      ]);
}
