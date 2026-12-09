import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// a download the user called off
class TransferCancelled implements Exception {
  const TransferCancelled();
}

/// A Tether Cam found on the network.
class CameraAddress {
  final String host;
  final int port;
  final String model;
  const CameraAddress(this.host, this.port, this.model);
  String get base => 'http://$host:$port';
}

/// quarter turns (clockwise) for an EXIF orientation
int exifTurns(int o) => o == 6 ? 1 : o == 8 ? 3 : o == 3 ? 2 : 0;

/// A photo the camera reported as stored.
class PhotoEvent {
  final String name;
  final String? preview;
  final String? jpg;
  final int jpgSize;
  final String? raw;
  final int rawSize;
  final int t; // when the camera wrote it (camera clock, ms); 0 when unknown
  final int rot; // EXIF orientation of the JPG: 1 upright, 6 / 8 turned, 3 upside down
  const PhotoEvent(this.name, {this.preview, this.jpg, this.jpgSize = 0, this.raw, this.rawSize = 0, this.t = 0, this.rot = 1});

  /// quarter turns that stand a preview or thumbnail (which carry no orientation of their own) upright
  int get turns => exifTurns(rot);

  /// one entry of /list: a shot already on the card; its preview is cut from the JPG (or the ARW)
  PhotoEvent.fromList(Map<String, dynamic> j)
      : name = j['name'] as String,
        preview = (j['jpg'] ?? j['raw']) as String?,
        jpg = j['jpg'] as String?,
        jpgSize = (j['jpgSize'] as num?)?.toInt() ?? 0,
        raw = j['raw'] as String?,
        rawSize = (j['rawSize'] as num?)?.toInt() ?? 0,
        t = (j['t'] as num?)?.toInt() ?? 0,
        rot = (j['rot'] as num?)?.toInt() ?? 1;

  /// the /list form, for keeping the card's listing on the phone
  Map<String, dynamic> toListJson() => {'name': name, 'jpg': jpg, 'jpgSize': jpgSize, 'raw': raw, 'rawSize': rawSize, 't': t, 'rot': rot};

  /// card path: identifies a shot for importing (the size can still grow while the camera writes)
  String get key => '${jpg ?? raw}';

  PhotoEvent.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        preview = j['preview'] as String?,
        jpg = j['jpg'] as String?,
        jpgSize = (j['jpgSize'] as num?)?.toInt() ?? 0,
        raw = j['raw'] as String?,
        rawSize = (j['rawSize'] as num?)?.toInt() ?? 0,
        t = (j['t'] as num?)?.toInt() ?? 0,
        rot = (j['rot'] as num?)?.toInt() ?? 1;
}

/// Finds cameras: listens for the UDP beacon, and in parallel sweeps the phone's /24 subnets for :8080/info
/// (covers the phone's own hotspot, where broadcasts are not always delivered).
class Discovery {
  static const beaconPort = 47800;

  static Future<CameraAddress?> find({Duration timeout = const Duration(seconds: 8)}) async {
    final done = Completer<CameraAddress?>();
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, beaconPort, reuseAddress: true);
      sock.broadcastEnabled = true;
      sock.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = sock!.receive();
        if (d == null) return;
        final p = utf8.decode(d.data, allowMalformed: true).trim().split(' ');
        if (p.length >= 4 && p[0] == 'SONYTETHER' && !done.isCompleted) {
          done.complete(CameraAddress(p[2], int.tryParse(p[3]) ?? 8080, p.sublist(4).join(' ')));
        }
      });
    } catch (_) {}
    _sweep(done);
    final r = await done.future.timeout(timeout, onTimeout: () => null);
    sock?.close();
    return r;
  }

  static Future<void> _sweep(Completer<CameraAddress?> done) async {
    final prefixes = <String>{};
    for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in ni.addresses) {
        final parts = a.address.split('.');
        if (parts.length == 4 && !a.isLoopback) prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
      }
    }
    for (final pre in prefixes) {
      final hosts = [for (var i = 1; i < 255; i++) '$pre.$i'];
      for (var k = 0; k < hosts.length && !done.isCompleted; k += 48) {
        await Future.wait(hosts.skip(k).take(48).map((h) async {
          final cam = await probe(h);
          if (cam != null && !done.isCompleted) done.complete(cam);
        }));
      }
    }
  }

  /// GET http://host:port/info; returns the camera if it answers as a Tether Cam.
  static Future<CameraAddress?> probe(String host, {int port = 8080}) async {
    final c = HttpClient()..connectionTimeout = const Duration(milliseconds: 700);
    try {
      final req = await c.getUrl(Uri.parse('http://$host:$port/info'));
      final res = await req.close().timeout(const Duration(seconds: 2));
      final body = await res.transform(utf8.decoder).join();
      final j = jsonDecode(body) as Map<String, dynamic>;
      if (j.containsKey('model')) return CameraAddress(host, port, j['model'] as String);
    } catch (e) {
      print('tether: probe $host failed: $e'); // ignore: avoid_print
    } finally {
      c.close(force: true);
    }
    return null;
  }
}

/// Talks to one camera: event stream, MJPEG live view, file download, shutter.
class CameraClient {
  final CameraAddress cam;
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  CameraClient(this.cam);

  /// Event lines from /events. The stream ends when the connection drops.
  /// The camera's event lines. Resumes after [after] when [boot] is the same camera run (missed shots are resent).
  /// The camera pings every 10 s: 25 s of silence means the link died without either side being told, so this
  /// stream ends with a TimeoutException and the caller reconnects.
  Stream<Map<String, dynamic>> events({int? after, String? boot}) async* {
    final q = after != null && boot != null ? '?after=$after&boot=$boot' : '';
    final req = await _http.getUrl(Uri.parse('${cam.base}/events$q'));
    final res = await req.close();
    await for (final line in res.transform(utf8.decoder).transform(const LineSplitter()).timeout(const Duration(seconds: 25))) {
      if (line.trim().isEmpty) continue;
      yield jsonDecode(line) as Map<String, dynamic>;
    }
  }

  /// JPEG frames from /live (multipart, each part carries Content-Length).
  Stream<Uint8List> live() async* {
    final req = await _http.getUrl(Uri.parse('${cam.base}/live'));
    final res = await req.close();
    var data = Uint8List(0);
    await for (final chunk in res) {
      final joined = Uint8List(data.length + chunk.length)
        ..setRange(0, data.length, data)
        ..setRange(data.length, data.length + chunk.length, chunk);
      data = joined;
      while (true) {
        final head = _indexOf(data, const [13, 10, 13, 10]);
        if (head < 0) break;
        final headers = latin1.decode(data.sublist(0, head));
        final m = RegExp(r'Content-Length:\s*(\d+)', caseSensitive: false).firstMatch(headers);
        if (m == null) {
          data = data.sublist(head + 4);
          continue;
        }
        final len = int.parse(m.group(1)!);
        final start = head + 4;
        if (data.length < start + len) break;
        yield Uint8List.sublistView(data, start, start + len);
        data = data.sublist(start + len);
      }
    }
  }

  /// The camera's ~1616 px screennail for a stored file: a few hundred KB, so it arrives in well under a second.
  Future<Uint8List> preview(String path) => _get('/preview', path);

  Future<Uint8List> download(String path, {void Function(int got, int total)? progress}) =>
      _get('/file', path, progress: progress);

  Future<Uint8List> _get(String endpoint, String path, {void Function(int got, int total)? progress}) async {
    final req = await _http.getUrl(Uri.parse('${cam.base}$endpoint?path=${Uri.encodeQueryComponent(path)}'));
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode} for $path');
    final total = res.contentLength;
    final out = BytesBuilder(copy: false);
    await for (final c in res) {
      out.add(c);
      progress?.call(out.length, total);
    }
    return out.takeBytes();
  }

  /// The newest [limit] shots on the camera's card, newest first.
  Future<List<PhotoEvent>> list({int limit = 300}) async {
    final req = await _http.getUrl(Uri.parse('${cam.base}/list?limit=$limit'));
    final res = await req.close();
    final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    return [for (final s in (j['shots'] as List).cast<Map<String, dynamic>>()) PhotoEvent.fromList(s)];
  }

  /// Exposure state, optionally after applying [op] (ap+ ap- ss+ ss- iso=N ev=N wb=NAME).
  Future<Map<String, dynamic>> exposure([String? op]) async {
    final q = op == null ? '' : '?op=${Uri.encodeQueryComponent(op)}';
    final req = await _http.getUrl(Uri.parse('${cam.base}/exposure$q'));
    final res = await req.close();
    return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
  }

  /// Stream an original straight to [file], so a 15 MB JPEG never sits in memory.
  /// Returns the bytes received (= the card file's size: a short read throws).
  Future<int> downloadTo(String path, File file, {void Function(int got, int total)? progress, bool Function()? cancelled}) async {
    final req = await _http.getUrl(Uri.parse('${cam.base}/file?path=${Uri.encodeQueryComponent(path)}'));
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode} for $path');
    final total = res.contentLength;
    final tmp = File('${file.path}.part');
    final sink = tmp.openWrite();
    var got = 0;
    try {
      await for (final c in res) {
        if (cancelled?.call() ?? false) throw const TransferCancelled();
        sink.add(c);
        got += c.length;
        progress?.call(got, total);
      }
    } on TransferCancelled {
      await sink.close();
      await tmp.delete().catchError((_) => tmp);
      rethrow;
    } finally {
      await sink.close();
    }
    if (total > 0 && got != total) throw HttpException('short read $got/$total for $path');
    await tmp.rename(file.path);
    return got;
  }

  /// Camera-side jobs and focus: /timer /interval /bracket /stop /job /focus /mf
  Future<Map<String, dynamic>> command(String path, [Map<String, String> q = const {}]) async {
    final uri = Uri.parse('${cam.base}$path').replace(queryParameters: q.isEmpty ? null : q);
    final req = await _http.getUrl(uri);
    final res = await req.close();
    return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
  }

  /// delete a JPG-only shot from the card through the camera's image database; the camera checks [size] first.
  /// Answers {"deleted":true} or {"skipped":"raw"|"size"|"missing"|"protected"} or {"error":…}.
  /// [user]: the user's own delete from the SD card view: any shot, its RAW too (not only originals the phone holds).
  Future<Map<String, dynamic>> deleteFromCard(String path, int size, {bool user = false}) async {
    final uri = Uri.parse('${cam.base}/delete').replace(queryParameters: {'path': path, 'size': '$size', if (user) 'user': '1'});
    final res = await (await _http.getUrl(uri)).close();
    return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
  }

  Future<void> shutter() async {
    final req = await _http.getUrl(Uri.parse('${cam.base}/shutter'));
    await (await req.close()).drain<void>();
  }

  void close() => _http.close(force: true);

  static int _indexOf(Uint8List d, List<int> pat) {
    outer:
    for (var i = 0; i <= d.length - pat.length; i++) {
      for (var k = 0; k < pat.length; k++) {
        if (d[i + k] != pat[k]) continue outer;
      }
      return i;
    }
    return -1;
  }
}
