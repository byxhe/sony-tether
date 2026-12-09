import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/mpf.dart';

/// width of a JPEG from its first SOF marker
int sofWidth(Uint8List b) {
  var i = 2;
  while (i + 9 < b.length) {
    final m = b[i + 1], len = b[i + 2] << 8 | b[i + 3];
    if (m >= 0xc0 && m <= 0xc3) return b[i + 7] << 8 | b[i + 8];
    i += 2 + len;
  }
  return 0;
}

void main() {
  final sample = File('/tmp/tether-mpf/sample.jpg');
  test('cuts the MPF preview out of a Sony original', () {
    final pv = mpfPreview(sample.path)!;
    expect(pv.length, greaterThan(100 * 1024));
    expect(pv.length, lessThan(2 * 1024 * 1024));
    expect(sofWidth(pv), 1616);
  }, skip: !sample.existsSync());

  test('reads the shooting time from EXIF', () {
    final t = exifTakenAt(sample.path)!;
    final d = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
    expect(d.year, greaterThan(2015));
  }, skip: !sample.existsSync());
}
