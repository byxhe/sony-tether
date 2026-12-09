import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/mpf.dart';

void main() {
  final sample = File('/tmp/tether-mpf/sample.jpg');
  test('rewrites the shooting time in place, same size, readable after', () async {
    final copy = File('/tmp/tether-mpf/edit.jpg');
    await sample.copy(copy.path);
    final before = await copy.length();
    final offsets = exifTimeOffsets(copy.path);
    expect(offsets.length, greaterThanOrEqualTo(2));
    final wall = DateTime.utc(2026, 10, 3, 14, 25, 9);
    final f = await copy.open(mode: FileMode.append);
    for (final o in offsets) {
      await f.setPosition(o);
      await f.writeFrom(Uint8List.fromList(exifTimeText(wall).codeUnits));
    }
    await f.close();
    expect(await copy.length(), before);
    expect(exifTakenAt(copy.path), wall.millisecondsSinceEpoch);
    expect(mpfPreview(copy.path), isNotNull); // the rest of the file untouched
  }, skip: !sample.existsSync());
}
