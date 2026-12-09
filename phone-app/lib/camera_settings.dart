import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ui_parts.dart';

/// The camera's Fn settings on the phone, as Tether Cam shows them (GET /settings): focus mode, focus area, metering,
/// drive, white balance, DRO, picture effect, and silent shooting. Tiles like the camera's Fn menu; a tap opens the
/// values below it, with the same drawings and Korean names as on the camera.
class CameraSettingsPanel extends StatefulWidget {
  /// the camera's /settings answer (null: not connected, or a camera app without it)
  final Map<String, dynamic>? settings;
  final Future<void> Function(String kind, String value) onSet;
  const CameraSettingsPanel({super.key, required this.settings, required this.onSet});

  static const kinds = ['focus', 'area', 'metering', 'drive', 'wb', 'dro', 'effect'];

  @override
  State<CameraSettingsPanel> createState() => _CameraSettingsPanelState();
}

class _CameraSettingsPanelState extends State<CameraSettingsPanel> {
  String? _open; // the kind whose values are shown
  String? _pending; // kind:value sent, not answered yet

  Future<void> _set(String kind, String value) async {
    setState(() => _pending = '$kind:$value');
    await widget.onSet(kind, value);
    if (mounted) setState(() => _pending = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    if (s == null) {
      return Text('카메라와 연결되면 쓸 수 있어요 (Tether Cam 0.15 이상)', style: TextStyle(color: dim));
    }
    final tiles = <Widget>[
      for (final k in CameraSettingsPanel.kinds)
        if (s[k] is Map) _tile(k, (s[k] as Map).cast<String, dynamic>()),
      _silentTile(s['silent'] == true),
    ];
    final open = _open != null && s[_open] is Map ? (s[_open] as Map).cast<String, dynamic>() : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 520 ? 8 : 4;
        final w = (box.maxWidth - (cols - 1) * 6) / cols;
        return Wrap(spacing: 6, runSpacing: 6, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
      }),
      if (open != null) ...[
        const SizedBox(height: 10),
        _values(_open!, open),
      ],
    ]);
  }

  Widget _tile(String kind, Map<String, dynamic> m) {
    final values = (m['values'] as List? ?? const []).cast<String>();
    final i = values.indexOf('${m['value']}');
    final label = i >= 0 ? (m['labels'] as List)[i] as String : '${m['value']}';
    final on = _open == kind;
    return GestureDetector(
      onTap: () => setState(() => _open = on ? null : kind),
      child: _box(
        on: on,
        child: Column(children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text('${m['title']}', maxLines: 1, style: TextStyle(fontSize: 10, color: on ? accent : dim))),
          Expanded(child: Center(child: _value(kind, '${m['value']}', label, on ? accent : Colors.white, 30))),
        ]),
      ),
    );
  }

  Widget _silentTile(bool on) => GestureDetector(
        onTap: () => _set('silent', on ? 'false' : 'true'),
        child: _box(
          on: on,
          child: Column(children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text('조용한 촬영', style: TextStyle(fontSize: 10, color: on ? accent : dim))),
            Expanded(
              child: Center(
                child: CustomPaint(size: const Size(30, 22), painter: _SilentPainter(on ? accent : const Color(0xff8e8e93), on)),
              ),
            ),
          ]),
        ),
      );

  /// the values of one setting side by side, the current one highlighted, the full name of the current one above
  Widget _values(String kind, Map<String, dynamic> m) {
    final values = (m['values'] as List? ?? const []).cast<String>();
    final names = (m['names'] as List? ?? const []).cast<String>();
    final labels = (m['labels'] as List? ?? const []).cast<String>();
    final cur = values.indexOf('${m['value']}');
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('${m['title']}', style: TextStyle(fontSize: 12, color: dim)),
          const Spacer(),
          Text(cur >= 0 && cur < names.length ? names[cur] : '', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          height: 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final on = i == cur;
              final busy = _pending == '$kind:${values[i]}';
              return GestureDetector(
                onTap: on ? null : () => _set(kind, values[i]),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 58),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: on ? accent : (appTheme.value.glass ? const Color(0x14ffffff) : const Color(0xff2c2c2e)),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: busy ? accent : Colors.transparent),
                  ),
                  child: Center(child: _value(kind, values[i], i < labels.length ? labels[i] : values[i], on ? Colors.black : Colors.white, 34)),
                ),
              );
            },
          ),
        ),
      ]);
    const pad = EdgeInsets.fromLTRB(10, 8, 10, 10);
    if (appTheme.value.glass) return surface(radius: 16, padding: pad, child: body);
    return Container(
      decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
      padding: pad,
      child: body,
    );
  }

  /// a tile's background: flat (basic theme) or glass
  static Widget _box({required bool on, required Widget child}) {
    const pad = EdgeInsets.fromLTRB(4, 5, 4, 4);
    if (appTheme.value.glass) return surface(height: 64, radius: 14, selected: on, padding: pad, child: child);
    return Container(
      height: 64,
      decoration: BoxDecoration(
        color: on ? accent.withValues(alpha: 0.18) : cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: on ? accent : Colors.transparent),
      ),
      padding: pad,
      child: child,
    );
  }

  /// a value as the camera shows it: its drawing when there is one, else its short label
  static Widget _value(String kind, String v, String label, Color color, double size) {
    if (SettingGlyph.has(kind, v)) return CustomPaint(size: Size(size, size * 0.72), painter: SettingGlyph(kind, v, color));
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(label, maxLines: 1, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

/// The drawings for metering, focus area, drive and three white balances: the same as Tether Cam's (Glyphs.java),
/// this app's own frames, circles and brackets.
class SettingGlyph extends CustomPainter {
  final String kind, v;
  final Color color;
  SettingGlyph(this.kind, this.v, this.color);

  static bool has(String kind, String v) =>
      kind == 'metering' || kind == 'area' || kind == 'drive' || (kind == 'wb' && (v == 'daylight' || v == 'cloudy-daylight' || v == 'shade'));

  @override
  void paint(Canvas c, Size size) {
    final s = size.width, h = s * 0.72, x = size.width / 2, y = size.height / 2;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final fill = Paint()..color = color;
    final frame = Rect.fromCenter(center: Offset(x, y), width: s, height: h);
    if (kind == 'metering') {
      c.drawRect(frame, line);
      if (v == 'multi') {
        c.drawCircle(Offset(x, y), h * 0.28, line);
        c.drawLine(Offset(frame.left, y), Offset(x - h * 0.28, y), line);
        c.drawLine(Offset(x + h * 0.28, y), Offset(frame.right, y), line);
        c.drawCircle(Offset(x, y), h * 0.06, fill);
      } else if (v.contains('center-weighted')) {
        c.drawCircle(Offset(x, y), h * 0.34, line);
      } else if (v.contains('spot')) {
        c.drawCircle(Offset(x, y), h * 0.16, line);
        c.drawCircle(Offset(x, y), h * 0.05, fill);
      } else if (v.contains('average')) {
        c.drawRect(frame.deflate(math.min(s * 0.12, h * 0.18)), line);
      } else {
        final r = h * 0.26;
        for (var i = 0; i < 4; i++) {
          final a = math.pi / 4 * i, dx = math.cos(a) * r, dy = math.sin(a) * r;
          c.drawLine(Offset(x - dx, y - dy), Offset(x + dx, y + dy), line);
        }
      }
    } else if (kind == 'area') {
      if (v == 'wide') {
        _corners(c, frame, s * 0.18, line);
      } else if (v == 'multi' || v == 'zone') {
        final g = h * 0.2;
        for (var i = -1; i <= 1; i++) {
          for (var j = -1; j <= 1; j++) {
            c.drawRect(Rect.fromCenter(center: Offset(x + i * g * 1.3, y + j * g * 1.3), width: g, height: g), line);
          }
        }
      } else if (v == 'center') {
        c.drawRect(frame, line);
        _corners(c, Rect.fromCenter(center: Offset(x, y), width: h * 0.44, height: h * 0.44), h * 0.12, line);
      } else if (v == 'flex-spot' || v == 'spot') {
        c.drawRect(Rect.fromCenter(center: Offset(x, y), width: h * 0.4, height: h * 0.4), line);
        final a = h * 0.44, b = h * 0.28;
        c.drawLine(Offset(x - a, y), Offset(x - b, y), line);
        c.drawLine(Offset(x + b, y), Offset(x + a, y), line);
        c.drawLine(Offset(x, y - a), Offset(x, y - b), line);
        c.drawLine(Offset(x, y + b), Offset(x, y + a), line);
      } else if (v == 'local') {
        c.drawRect(Rect.fromCenter(center: Offset(x, y), width: h * 0.28, height: h * 0.28), line);
        final d = h * 0.32, r = h * 0.05;
        for (final o in [Offset(-d, 0), Offset(d, 0), Offset(0, -d), Offset(0, d)]) {
          c.drawCircle(Offset(x, y) + o, r, fill);
        }
      } else {
        c.drawRect(frame, line);
        c.drawCircle(Offset(x, y), h * 0.22, line);
      }
    } else if (kind == 'drive') {
      final w = s * 0.5, hh = h * 0.7;
      if (v.contains('burst')) {
        c.drawRect(Rect.fromCenter(center: Offset(x + s * 0.1, y - h * 0.1), width: w, height: hh), line);
        final front = Rect.fromCenter(center: Offset(x - s * 0.06, y + h * 0.06), width: w, height: hh);
        c.drawRect(front, Paint()..color = const Color(0xff1c1c1e));
        c.drawRect(front, line);
      } else if (v == 'bracket') {
        c.drawRect(Rect.fromCenter(center: Offset(x, y), width: w, height: hh), line);
        c.drawLine(Offset(x - w * 0.25, y), Offset(x + w * 0.25, y), line);
        c.drawLine(Offset(x - w * 0.95, y - hh * 0.3), Offset(x - w * 0.95, y + hh * 0.3), line);
        c.drawLine(Offset(x + w * 0.95, y - hh * 0.3), Offset(x + w * 0.95, y + hh * 0.3), line);
      } else {
        c.drawRect(Rect.fromCenter(center: Offset(x, y), width: w, height: hh), line);
      }
    } else if (kind == 'wb') {
      if (v == 'daylight') {
        final r = h * 0.2;
        c.drawCircle(Offset(x, y), r, line);
        for (var i = 0; i < 8; i++) {
          final a = math.pi / 4 * i;
          c.drawLine(Offset(x + math.cos(a) * r * 1.5, y + math.sin(a) * r * 1.5), Offset(x + math.cos(a) * r * 2.1, y + math.sin(a) * r * 2.1), line);
        }
      } else if (v == 'cloudy-daylight') {
        final r = h * 0.18;
        c.drawCircle(Offset(x - r, y + r * 0.3), r, line);
        c.drawCircle(Offset(x + r * 0.2, y - r * 0.4), r * 1.3, line);
        c.drawCircle(Offset(x + r * 1.3, y + r * 0.3), r, line);
        c.drawLine(Offset(x - r * 2, y + r * 1.3), Offset(x + r * 2.3, y + r * 1.3), line);
      } else {
        final r = h * 0.4;
        c.drawLine(Offset(x - r * 1.3, y), Offset(x, y - r), line);
        c.drawLine(Offset(x, y - r), Offset(x + r * 1.3, y), line);
        c.drawLine(Offset(x - r, y), Offset(x - r, y + r), line);
        c.drawLine(Offset(x + r, y), Offset(x + r, y + r), line);
      }
    }
  }

  static void _corners(Canvas c, Rect r, double len, Paint p) {
    c.drawLine(r.topLeft, r.topLeft + Offset(len, 0), p);
    c.drawLine(r.topLeft, r.topLeft + Offset(0, len), p);
    c.drawLine(r.topRight, r.topRight + Offset(-len, 0), p);
    c.drawLine(r.topRight, r.topRight + Offset(0, len), p);
    c.drawLine(r.bottomLeft, r.bottomLeft + Offset(len, 0), p);
    c.drawLine(r.bottomLeft, r.bottomLeft + Offset(0, -len), p);
    c.drawLine(r.bottomRight, r.bottomRight + Offset(-len, 0), p);
    c.drawLine(r.bottomRight, r.bottomRight + Offset(0, -len), p);
  }

  @override
  bool shouldRepaint(SettingGlyph old) => old.kind != kind || old.v != v || old.color != color;
}

/// silent shooting: a shutter with a slash (as on Tether Cam's screen)
class _SilentPainter extends CustomPainter {
  final Color color;
  final bool on;
  _SilentPainter(this.color, this.on);

  @override
  void paint(Canvas c, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    final o = size.center(Offset.zero);
    c.drawCircle(o, 9, p);
    c.drawCircle(o, 4, p);
    if (on) c.drawLine(o + const Offset(-12, 12), o + const Offset(12, -12), p);
  }

  @override
  bool shouldRepaint(_SilentPainter old) => old.color != color || old.on != on;
}
