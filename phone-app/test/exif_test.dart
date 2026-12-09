import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Flutter applies EXIF orientation 6 when decoding', () async {
    final bytes = File('test/rot6.jpg').readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final img = (await codec.getNextFrame()).image;
    // the file is 640x424 stored; orientation 6 means it should come out 424x640
    // ignore: avoid_print
    print('decoded ${img.width}x${img.height}');
  });
}
