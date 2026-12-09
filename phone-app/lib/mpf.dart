import 'dart:io';
import 'dart:typed_data';

/// The ~1616x1080 preview Sony writes into every JPG (the largest non-primary image of the APP2 "MPF" index),
/// cut out of an original on the phone; null when the file has none. Same parsing as Tether Cam's Previews.java.
/// Reads only the header and the preview itself, so it is cheap even for a 15 MB original.
Uint8List? mpfPreview(String path) {
  final f = File(path).openSync();
  try {
    final len = f.lengthSync();
    final head = f.readSync(len < 128 * 1024 ? len : 128 * 1024);
    var i = 2;
    while (i + 4 < head.length && head[i] == 0xff) {
      final marker = head[i + 1];
      if (marker == 0xda) break; // start of scan: no MPF before the image data
      final segLen = _u16(head, i + 2, false);
      if (marker == 0xe2 && i + 8 < head.length && head[i + 4] == 0x4d && head[i + 5] == 0x50 && head[i + 6] == 0x46) {
        final base = i + 8;
        final le = head[base] == 0x49;
        final ifd = base + _u32(head, base + 4, le);
        final n = _u16(head, ifd, le);
        for (var k = 0; k < n; k++) {
          final e = ifd + 2 + 12 * k;
          if (_u16(head, e, le) != 0xb002) continue; // MP Entry
          final count = _u32(head, e + 4, le) ~/ 16, at = base + _u32(head, e + 8, le);
          var bestSize = 0, bestOff = 0;
          for (var j = 1; j < count; j++) { // entry 0 is the full image
            final size = _u32(head, at + 16 * j + 4, le), off = _u32(head, at + 16 * j + 8, le);
            if (off != 0 && size > bestSize) {
              bestSize = size;
              bestOff = base + off;
            }
          }
          if (bestSize <= 0 || bestSize > 4 * 1024 * 1024 || bestOff + bestSize > len) return null;
          f.setPositionSync(bestOff);
          final out = f.readSync(bestSize);
          return out.length > 4 && out[0] == 0xff && out[1] == 0xd8 ? out : null;
        }
        return null;
      }
      i += 2 + segLen;
    }
    return null;
  } finally {
    f.closeSync();
  }
}

int _u16(Uint8List b, int i, bool le) => le ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1];

int _u32(Uint8List b, int i, bool le) =>
    le ? b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24 : b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3];

/// Shooting time from a JPG's EXIF DateTimeOriginal (0x9003), as the camera's wall clock read as if it were UTC
/// (EXIF carries no time zone); null when the file has none. Same scale as [wallClockNow], so they sort together.
int? exifTakenAt(String path) {
  final f = File(path).openSync();
  try {
    final len = f.lengthSync();
    final h = f.readSync(len < 64 * 1024 ? len : 64 * 1024);
    if (h.length < 20 || h[2] != 0xff || h[3] != 0xe1 || h[6] != 0x45 || h[7] != 0x78) return null; // APP1 "Exif"
    const base = 12; // TIFF header after "Exif\0\0"
    final le = h[base] == 0x49;
    int? find(int ifd, int tag) {
      if (ifd + 2 > h.length) return null;
      final n = _u16(h, ifd, le);
      for (var k = 0; k < n; k++) {
        final e = ifd + 2 + 12 * k;
        if (e + 12 > h.length) return null;
        if (_u16(h, e, le) == tag) return e;
      }
      return null;
    }

    final ifd0 = base + _u32(h, base + 4, le);
    final ptr = find(ifd0, 0x8769); // Exif sub-IFD
    if (ptr == null) return null;
    final dto = find(base + _u32(h, ptr + 8, le), 0x9003);
    if (dto == null) return null;
    final at = base + _u32(h, dto + 8, le);
    if (at + 19 > h.length) return null;
    final s = String.fromCharCodes(h.sublist(at, at + 19)); // "YYYY:MM:DD HH:MM:SS"
    final m = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)$').firstMatch(s);
    if (m == null) return null;
    int g(int i) => int.parse(m.group(i)!);
    return DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6)).millisecondsSinceEpoch;
  } finally {
    f.closeSync();
  }
}

/// the phone's wall clock on the same scale as [exifTakenAt]: a shot just received sorts where its EXIF will put it
int wallClockNow() {
  final n = DateTime.now();
  return DateTime.utc(n.year, n.month, n.day, n.hour, n.minute, n.second, n.millisecond).millisecondsSinceEpoch;
}

/// file offsets of the 19-character time values a shooting-time fix rewrites in place: IFD0 DateTime (0x0132) and
/// EXIF DateTimeOriginal / DateTimeDigitized (0x9003 / 0x9004). Same length before and after, so nothing moves.
List<int> exifTimeOffsets(String path) {
  final f = File(path).openSync();
  try {
    final len = f.lengthSync();
    final h = f.readSync(len < 64 * 1024 ? len : 64 * 1024);
    if (h.length < 20 || h[2] != 0xff || h[3] != 0xe1 || h[6] != 0x45 || h[7] != 0x78) return const [];
    const base = 12;
    final le = h[base] == 0x49;
    final out = <int>[];
    int? scan(int ifd, Set<int> tags, {int? want}) {
      if (ifd + 2 > h.length) return null;
      int? found;
      final n = _u16(h, ifd, le);
      for (var k = 0; k < n; k++) {
        final e = ifd + 2 + 12 * k;
        if (e + 12 > h.length) break;
        final tag = _u16(h, e, le);
        if (tags.contains(tag) && _u16(h, e + 2, le) == 2 && _u32(h, e + 4, le) >= 19) {
          final at = base + _u32(h, e + 8, le);
          if (at + 19 <= h.length) out.add(at);
        }
        if (tag == want) found = e;
      }
      return found;
    }

    final ptr = scan(base + _u32(h, base + 4, le), {0x0132}, want: 0x8769);
    if (ptr != null) scan(base + _u32(h, ptr + 8, le), {0x9003, 0x9004});
    return out;
  } finally {
    f.closeSync();
  }
}

/// "YYYY:MM:DD HH:MM:SS" for a wall-clock time held as UTC (the [exifTakenAt] scale)
String exifTimeText(DateTime wall) {
  String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
  return '${p(wall.year, 4)}:${p(wall.month)}:${p(wall.day)} ${p(wall.hour)}:${p(wall.minute)}:${p(wall.second)}';
}
