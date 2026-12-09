import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Which live view helpers are on.
/// Waveform, vectorscope, false colour and EL Zone follow Sony's Monitor & Control (computed on the phone, as there).
class AssistOptions {
  bool grid, histogram, peaking, zebra, waveform, vectorscope;
  String mask; // crop mask: '' (off), '1:1', '4:5', '16:9', '2.39:1'
  String colors; // exposure colours over the picture: '' (off), 'false' (false colour), 'el' (EL Zone stops)
  AssistOptions(
      {this.grid = false,
      this.histogram = false,
      this.peaking = false,
      this.zebra = false,
      this.waveform = false,
      this.vectorscope = false,
      this.mask = '',
      this.colors = ''});

  static const masks = ['', '1:1', '4:5', '16:9', '2.39:1'];

  double? get maskRatio {
    if (mask.isEmpty) return null;
    final p = mask.split(':');
    return double.parse(p[0]) / double.parse(p[1]);
  }
  bool get needsAnalysis => histogram || peaking || zebra || waveform || vectorscope || colors.isNotEmpty;
  bool get needsOverlay => peaking || zebra || colors.isNotEmpty;
}

/// Result of analysing one live frame: a luma histogram and an overlay image (focus peaking + zebra).
class Analysis {
  final List<int> hist; // 64 bins
  final ui.Image? overlay;
  final int width, height;
  final Uint32List? wave; // waveform: [waveCols columns × 64 levels] counts, level 0 at the bottom
  final Uint32List? scope; // vectorscope: 64 × 64 counts over Cb (x) and Cr (y)
  Analysis(this.hist, this.overlay, this.width, this.height, {this.wave, this.scope});

  static const waveCols = 128, levels = 64, scopeBins = 64;
}

/// False colour, after the usual cinema scale (IRE of the picture's brightness): purple crushed, blue near black,
/// green middle grey, pink skin, yellow near clipping, red clipped; the rest stays grey.
int falseColor(int luma) {
  final ire = luma * 100 ~/ 255;
  if (ire < 3) return 0xff7a00d4;
  if (ire < 10) return 0xff2060ff;
  if (ire >= 38 && ire <= 43) return 0xff2ec84a;
  if (ire >= 52 && ire <= 57) return 0xffff7fb0;
  if (ire >= 97 && ire < 100) return 0xffffe000;
  if (ire >= 100) return 0xffff2020;
  final g = 40 + luma * 160 ~/ 255;
  return 0xff000000 | g << 16 | g << 8 | g;
}

/// EL Zone: one colour per stop from middle grey (18 %), −6 … +6, after the picture's sRGB brightness.
const elZoneColors = [
  0xff101010, 0xff3a0068, 0xff6a00a8, 0xff2040ff, 0xff00a0ff, 0xff00c8a0, // −6 … −1
  0xff808080, // 0: middle grey
  0xff40c040, 0xffb0e000, 0xffffe000, 0xffff9000, 0xffff3000, 0xfff4f4f4, // +1 … +6
];
final List<int> _elZoneLut = List<int>.generate(256, (v) {
  final c = v / 255;
  final lin = c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  final stops = lin <= 0 ? -6.0 : math.log(lin / 0.18) / math.ln2;
  return elZoneColors[(stops.round().clamp(-6, 6)) + 6];
});
int elZone(int luma) => _elZoneLut[luma];

/// Analyses live frames on the phone, one at a time (frames that arrive meanwhile are skipped), at 320 px wide.
class LiveAnalyzer {
  bool _busy = false;

  Future<Analysis?> analyze(Uint8List jpeg, AssistOptions o) async {
    if (_busy || !o.needsAnalysis) return null;
    _busy = true;
    try {
      final codec = await ui.instantiateImageCodec(jpeg, targetWidth: 320);
      final img = (await codec.getNextFrame()).image;
      final w = img.width, h = img.height;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      img.dispose();
      if (data == null) return null;
      final px = data.buffer.asUint8List();
      final luma = Uint8List(w * h);
      final hist = List<int>.filled(64, 0);
      final wave = o.waveform ? Uint32List(Analysis.waveCols * Analysis.levels) : null;
      final scope = o.vectorscope ? Uint32List(Analysis.scopeBins * Analysis.scopeBins) : null;
      for (var i = 0, j = 0; i < luma.length; i++, j += 4) {
        final r = px[j], g = px[j + 1], b = px[j + 2];
        final y = (r * 77 + g * 150 + b * 29) >> 8;
        luma[i] = y;
        hist[y >> 2]++;
        if (wave != null) wave[(i % w) * Analysis.waveCols ~/ w * Analysis.levels + (y >> 2)]++;
        if (scope != null) {
          // Cb, Cr (BT.601) in −128 … 127, to 64 bins each
          final cb = (-43 * r - 85 * g + 128 * b) >> 8, cr = (128 * r - 107 * g - 21 * b) >> 8;
          scope[((cr + 128) >> 2).clamp(0, 63) * Analysis.scopeBins + ((cb + 128) >> 2).clamp(0, 63)]++;
        }
      }
      ui.Image? overlay;
      if (o.needsOverlay) {
        final out = Uint8List(w * h * 4);
        if (o.colors.isNotEmpty) {
          final map = o.colors == 'el' ? elZone : falseColor;
          for (var i = 0, k = 0; i < luma.length; i++, k += 4) {
            final c = map(luma[i]);
            out[k] = (c >> 16) & 0xff; out[k + 1] = (c >> 8) & 0xff; out[k + 2] = c & 0xff; out[k + 3] = 255;
          }
        }
        for (var y = 1; y < h - 1; y++) {
          for (var x = 1; x < w - 1; x++) {
            final i = y * w + x, k = i * 4;
            if (o.zebra && luma[i] >= 250 && ((x + y) ~/ 4).isEven) {
              out[k] = 255; out[k + 1] = 40; out[k + 2] = 40; out[k + 3] = 200;
              continue;
            }
            if (o.peaking) {
              final gx = luma[i + 1] - luma[i - 1], gy = luma[i + w] - luma[i - w];
              if (gx * gx + gy * gy > 2400) {
                out[k] = 255; out[k + 1] = 230; out[k + 2] = 0; out[k + 3] = 255;
              }
            }
          }
        }
        final c = Completer<ui.Image>();
        ui.decodeImageFromPixels(out, w, h, ui.PixelFormat.rgba8888, c.complete);
        overlay = await c.future;
      }
      return Analysis(hist, overlay, w, h, wave: wave, scope: scope);
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }
}

/// Draws grid, peaking/zebra overlay and the histogram over the live image rect.
class AssistPainter extends CustomPainter {
  final Rect imageRect;
  final AssistOptions opts;
  final Analysis? analysis;
  AssistPainter(this.imageRect, this.opts, this.analysis);

  @override
  void paint(Canvas canvas, Size size) {
    final a = analysis;
    if (a?.overlay != null && opts.needsOverlay) {
      final src = Rect.fromLTWH(0, 0, a!.width.toDouble(), a.height.toDouble());
      canvas.drawImageRect(a.overlay!, src, imageRect, Paint()..filterQuality = FilterQuality.low);
    }
    final ratio = opts.maskRatio;
    if (ratio != null) {
      // darken everything outside the crop, centred in the frame
      var w = imageRect.width, h = w / ratio;
      if (h > imageRect.height) {
        h = imageRect.height;
        w = h * ratio;
      }
      final crop = Rect.fromCenter(center: imageRect.center, width: w, height: h);
      final shade = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(imageRect)
        ..addRect(crop);
      canvas.drawPath(shade, Paint()..color = const Color(0xb0000000));
      canvas.drawRect(crop, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white70);
    }
    if (opts.grid) {
      final p = Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..strokeWidth = 1;
      for (var k = 1; k <= 2; k++) {
        final x = imageRect.left + imageRect.width * k / 3, y = imageRect.top + imageRect.height * k / 3;
        canvas.drawLine(Offset(x, imageRect.top), Offset(x, imageRect.bottom), p);
        canvas.drawLine(Offset(imageRect.left, y), Offset(imageRect.right, y), p);
      }
    }
    if (opts.histogram && a != null) {
      const hw = 140.0, hh = 64.0;
      final r = Rect.fromLTWH(imageRect.left + 8, imageRect.bottom - hh - 8, hw, hh);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), Paint()..color = const Color(0x99000000));
      final peak = a.hist.reduce((x, y) => x > y ? x : y).clamp(1, 1 << 30);
      final path = Path()..moveTo(r.left, r.bottom);
      for (var i = 0; i < a.hist.length; i++) {
        path.lineTo(r.left + r.width * i / (a.hist.length - 1), r.bottom - (r.height - 4) * (a.hist[i] / peak));
      }
      path
        ..lineTo(r.right, r.bottom)
        ..close();
      canvas.drawPath(path, Paint()..color = Colors.white.withValues(alpha: 0.8));
    }
    if (opts.waveform && a?.wave != null) _waveform(canvas, a!);
    if (opts.vectorscope && a?.scope != null) _vectorscope(canvas, a!);
  }

  /// brightness (up) by position across the picture (sideways), bottom right like M&C's
  void _waveform(Canvas canvas, Analysis a) {
    final ww = (imageRect.width * 0.34).clamp(120.0, 220.0), hh = ww * 0.5;
    final r = Rect.fromLTWH(imageRect.right - ww - 8, imageRect.bottom - hh - 8, ww, hh);
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), Paint()..color = const Color(0xb0000000));
    final guide = Paint()
      ..color = Colors.white24
      ..strokeWidth = 0.5;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = r.bottom - 2 - (r.height - 4) * f;
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), guide);
    }
    final perCol = a.width * a.height / Analysis.waveCols;
    final cw = r.width / Analysis.waveCols, lh = (r.height - 4) / Analysis.levels;
    final p = Paint();
    for (var x = 0; x < Analysis.waveCols; x++) {
      for (var l = 0; l < Analysis.levels; l++) {
        final n = a.wave![x * Analysis.levels + l];
        if (n == 0) continue;
        final alpha = (0.25 + 6 * n / perCol).clamp(0.25, 1.0);
        p.color = Color.fromRGBO(170, 255, 170, alpha);
        canvas.drawRect(Rect.fromLTWH(r.left + x * cw, r.bottom - 2 - (l + 1) * lh, cw + 0.3, lh + 0.3), p);
      }
    }
  }

  /// colour (angle) and saturation (distance) around a circle, top right; the line is the skin tone
  void _vectorscope(Canvas canvas, Analysis a) {
    final d = (imageRect.height * 0.36).clamp(90.0, 170.0);
    final r = Rect.fromLTWH(imageRect.right - d - 8, imageRect.top + 8, d, d);
    final c = r.center, rad = d / 2 - 3;
    canvas.drawCircle(c, d / 2, Paint()..color = const Color(0xb0000000));
    final guide = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white24
      ..strokeWidth = 0.6;
    canvas.drawCircle(c, rad, guide);
    canvas.drawCircle(c, rad * 0.5, guide);
    canvas.drawLine(c - Offset(rad, 0), c + Offset(rad, 0), guide);
    canvas.drawLine(c - Offset(0, rad), c + Offset(0, rad), guide);
    // skin tone line: about 123° on a scope (Cr up, Cb right)
    const skin = 123 * math.pi / 180;
    canvas.drawLine(c, c + Offset(math.cos(skin) * rad, -math.sin(skin) * rad), Paint()
      ..color = const Color(0x99ffb080)
      ..strokeWidth = 1);
    final total = a.width * a.height;
    final cell = 2 * rad / Analysis.scopeBins;
    final p = Paint();
    for (var y = 0; y < Analysis.scopeBins; y++) {
      for (var x = 0; x < Analysis.scopeBins; x++) {
        final n = a.scope![y * Analysis.scopeBins + x];
        if (n == 0) continue;
        // the bin's own colour: Cb, Cr back to RGB at mid brightness
        final cb = x * 4 - 126, cr = y * 4 - 126;
        final rr = (128 + 1.402 * cr).clamp(0, 255).toInt(), gg = (128 - 0.344 * cb - 0.714 * cr).clamp(0, 255).toInt(),
            bb = (128 + 1.772 * cb).clamp(0, 255).toInt();
        p.color = Color.fromARGB((60 + 4000 * n / total * 64).clamp(60, 255).toInt(), rr, gg, bb);
        canvas.drawRect(Rect.fromLTWH(c.dx - rad + x * cell, c.dy + rad - (y + 1) * cell, cell + 0.4, cell + 0.4), p);
      }
    }
  }

  @override
  bool shouldRepaint(AssistPainter old) => true; // opts is mutated in place, so compare nothing

}

/// The rect an image of [imageSize] occupies inside [box] with BoxFit.contain.
Rect containRect(Size imageSize, Size box) {
  final fitted = applyBoxFit(BoxFit.contain, imageSize, box);
  return Alignment.center.inscribe(fitted.destination, Offset.zero & box);
}
