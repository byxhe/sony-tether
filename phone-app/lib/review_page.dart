
import 'package:exif/exif.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'float_shutter.dart';

/// What the review screen needs from a received photo.
abstract class ReviewPhoto {
  String get name;
  bool get original;
  int get rating;
  bool get favorite;
  int get displayTurns; // quarter turns that stand the shown image upright
  ImageProvider get image;
  Future<Uint8List> bytes();
}

/// Full-screen review: only the photo. Pinch to zoom, one finger to move between shots, two fingers sideways to
/// show or hide the shooting info. While on the newest shot, new arrivals take over the screen.
class ReviewPage extends StatefulWidget {
  final List<ReviewPhoto> photos; // newest first; the live list, so new arrivals show up
  final ValueListenable<int> changes;
  final int initial;
  final void Function(ReviewPhoto p, int stars) onRate;
  final Future<void> Function(ReviewPhoto p) onFavorite;
  /// '' when there is nothing to do, else what the original is doing: "받기" (can fetch), "대기 중", "받는 중 40%"
  final String Function(ReviewPhoto p) originalState;
  final void Function(ReviewPhoto p) onFetchOriginal;
  final void Function(ReviewPhoto p) onRotate;
  final Future<void> Function(ReviewPhoto p)? onEditTime; // fix a wrong camera clock in the original's EXIF
  final FloatShutter? shutter; // opened from the main screen: the floating shutter and its switch (not from the gallery)
  const ReviewPage({
    super.key,
    required this.photos,
    required this.changes,
    required this.onRate,
    required this.onFavorite,
    required this.originalState,
    required this.onFetchOriginal,
    required this.onRotate,
    this.onEditTime,
    this.shutter,
    this.initial = 0,
  });

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  late int _count = widget.photos.length;
  final Map<int, TransformationController> _zoom = {};
  bool _zoomed = false;
  bool _showInfo = false;

  // two-finger swipe detection
  final Map<int, Offset> _start = {}, _now = {};
  bool _swipeFired = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    widget.changes.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.changes.removeListener(_onChanged);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    for (final z in _zoom.values) {
      z.dispose();
    }
    _pages.dispose();
    super.dispose();
  }

  void _onChanged() {
    final added = widget.photos.length - _count;
    _count = widget.photos.length;
    if (added > 0 && _pages.hasClients) {
      if (_index == 0 && !_zoomed) {
        _pages.jumpToPage(0); // following the newest: show the new shot
      } else {
        _index += added; // stay on the photo being looked at
        _pages.jumpToPage(_index);
      }
    }
    setState(() {});
  }

  TransformationController _zoomFor(ReviewPhoto p) {
    final key = identityHashCode(p);
    return _zoom.putIfAbsent(key, () {
      final c = TransformationController();
      c.addListener(() {
        final z = c.value.getMaxScaleOnAxis() > 1.01;
        if (z != _zoomed && identical(widget.photos.elementAtOrNull(_index), p)) setState(() => _zoomed = z);
      });
      return c;
    });
  }

  // ------------------------------------------------------------ gestures
  void _down(PointerDownEvent e) {
    _start[e.pointer] = e.position;
    _now[e.pointer] = e.position;
    if (_start.length == 2) {
      _swipeFired = false;
      setState(() {}); // two fingers: stop the pager from taking the gesture
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_start.containsKey(e.pointer)) return;
    _now[e.pointer] = e.position;
    if (_start.length != 2 || _swipeFired) return;
    final ids = _start.keys.toList();
    final s0 = _start[ids[0]]!, s1 = _start[ids[1]]!, n0 = _now[ids[0]]!, n1 = _now[ids[1]]!;
    final dx = ((n0.dx + n1.dx) - (s0.dx + s1.dx)) / 2, dy = ((n0.dy + n1.dy) - (s0.dy + s1.dy)) / 2;
    final d0 = (s0 - s1).distance, d1 = (n0 - n1).distance;
    final pinch = d0 == 0 ? 1.0 : d1 / d0;
    if (dx.abs() > 90 && dy.abs() < dx.abs() * 0.6 && pinch > 0.8 && pinch < 1.25) {
      _swipeFired = true;
      HapticFeedback.selectionClick();
      setState(() => _showInfo = !_showInfo);
    }
  }

  void _up(PointerEvent e) {
    _start.remove(e.pointer);
    _now.remove(e.pointer);
    if (_start.length < 2) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final current = photos.elementAtOrNull(_index);
    final pagerLocked = _zoomed || _start.length >= 2;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: Stack(fit: StackFit.expand, children: [
          PageView.builder(
            controller: _pages,
            physics: pagerLocked ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
            itemCount: photos.length,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (_, i) {
              final p = photos[i];
              final z = _zoomFor(p);
              return GestureDetector(
                onTap: () => setState(() => _showInfo = !_showInfo), // one tap: stars, heart and EXIF
                onDoubleTap: () => z.value = Matrix4.identity(),
                child: InteractiveViewer(
                  transformationController: z,
                  minScale: 1,
                  maxScale: 10,
                  child: SizedBox.expand(
                    child: RotatedBox(
                      quarterTurns: p.displayTurns,
                      child: Image(image: p.image, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              );
            },
          ),
          if (widget.shutter != null) FloatShutterLayer(ctl: widget.shutter!),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            top: 0,
            bottom: 0,
            width: _panelWidth(context),
            right: _showInfo ? 0 : -_panelWidth(context),
            child: current == null ? const SizedBox() : _InfoPanel(
                    photo: current,
                    index: _index,
                    total: photos.length,
                    onRate: (v) => setState(() => widget.onRate(current, v)),
                    onFavorite: () async {
                      await widget.onFavorite(current);
                      if (mounted) setState(() {});
                    },
                    originalState: widget.originalState(current),
                    onFetchOriginal: () => setState(() => widget.onFetchOriginal(current)),
                    onRotate: () => setState(() => widget.onRotate(current)),
                    shutter: widget.shutter,
                    onEditTime: widget.onEditTime == null || !current.original
                        ? null
                        : () async {
                            await widget.onEditTime!(current);
                            _Exif.forget();
                            if (mounted) setState(() {});
                          },
                  ),
          ),
        ]),
      ),
    );
  }

  double _panelWidth(BuildContext c) {
    final w = MediaQuery.sizeOf(c).width;
    return w < 600 ? w * 0.82 : 360;
  }
}

class _InfoPanel extends StatelessWidget {
  final ReviewPhoto photo;
  final int index, total;
  final ValueChanged<int> onRate;
  final VoidCallback onFavorite;
  final String originalState;
  final VoidCallback onFetchOriginal;
  final VoidCallback onRotate;
  final VoidCallback? onEditTime;
  final FloatShutter? shutter;
  const _InfoPanel({
    required this.photo,
    required this.index,
    required this.total,
    required this.onRate,
    required this.onFavorite,
    required this.originalState,
    required this.onFetchOriginal,
    required this.onRotate,
    this.onEditTime,
    this.shutter,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xd9101010),
      padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 20, 20, 20),
      child: FutureBuilder<List<MapEntry<String, String>>>(
        future: _Exif.of(photo),
        builder: (_, snap) {
          final rows = snap.data ?? const [];
          return ListView(children: [
            // the floating-shutter switch sits right of the name, where nothing else is: opened from the gallery the
            // spot is just empty and the panel looks the same
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(photo.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text('${total - index} / $total', style: const TextStyle(color: Colors.white54)),
                ]),
              ),
              if (shutter != null) FloatShutterToggle(ctl: shutter!),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              for (var i = 1; i <= 5; i++)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onRate(i == photo.rating ? 0 : i),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(i <= photo.rating ? Icons.star_rounded : Icons.star_outline_rounded,
                        size: 30, color: i <= photo.rating ? const Color(0xffffcc00) : Colors.white54),
                  ),
                ),
              const Spacer(),
              IconButton(tooltip: '오른쪽으로 돌리기', onPressed: onRotate, icon: const Icon(Icons.rotate_right, size: 26)),
              IconButton(
                tooltip: '사진첩 즐겨찾기',
                onPressed: onFavorite,
                icon: Icon(photo.favorite ? Icons.favorite : Icons.favorite_border,
                    size: 28, color: photo.favorite ? const Color(0xffff4d6d) : Colors.white70),
              ),
            ]),
            if (!photo.original)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  const Expanded(
                    child: Text('미리보기예요. 원본을 받으면 촬영 정보가 채워져요.', style: TextStyle(color: Colors.orangeAccent)),
                  ),
                  if (originalState == '받기')
                    FilledButton.icon(onPressed: onFetchOriginal, icon: const Icon(Icons.download, size: 18), label: const Text('원본 받기'))
                  else if (originalState.isNotEmpty)
                    Text(originalState, style: const TextStyle(color: Colors.white70)),
                ]),
              ),
            const Divider(height: 28, color: Colors.white24),
            if (snap.connectionState != ConnectionState.done) const LinearProgressIndicator(),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 96, child: Text(r.key, style: const TextStyle(color: Colors.white54))),
                  Expanded(
                    child: r.key == '촬영 시각' && onEditTime != null
                        // [수정] right after the time, on the same line
                        ? Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, children: [
                            Text(r.value, style: const TextStyle(fontSize: 15)),
                            GestureDetector(
                              onTap: onEditTime,
                              child: const Text('수정', style: TextStyle(fontSize: 14, color: Color(0xffff8a3d), fontWeight: FontWeight.w600)),
                            ),
                          ])
                        : Text(r.value, style: const TextStyle(fontSize: 15)),
                  ),
                ]),
              ),
            if (snap.connectionState == ConnectionState.done && rows.isEmpty)
              const Text('촬영 정보가 없어요.', style: TextStyle(color: Colors.white54)),
            const SizedBox(height: 24),
            const Text('화면을 한 번 탭하거나 두 손가락으로 옆으로 쓸면 닫혀요', style: TextStyle(color: Colors.white38, fontSize: 12)),
          ]);
        },
      ),
    );
  }
}

/// EXIF rows for a photo, parsed once per (photo, image bytes).
class _Exif {
  static final Map<int, Future<List<MapEntry<String, String>>>> _cache = {};

  /// after a shooting-time fix: read the files again
  static void forget() => _cache.clear();

  static Future<List<MapEntry<String, String>>> of(ReviewPhoto p) =>
      _cache.putIfAbsent(Object.hash(p, p.original), () async => _parse(await p.bytes(), p.original));

  static Future<List<MapEntry<String, String>>> _parse(Uint8List jpg, bool original) async {
    final rows = <MapEntry<String, String>>[];
    Map<String, IfdTag> t;
    try {
      t = await readExifFromBytes(jpg);
    } catch (_) {
      return rows;
    }
    String? v(String k) {
      final s = t[k]?.printable.trim();
      return (s == null || s.isEmpty || s == '0') ? null : s;
    }

    void add(String label, String? value) {
      if (value != null && value.isNotEmpty) rows.add(MapEntry(label, value));
    }

    final artist = v('Image Artist');
    if (artist != null && artist.startsWith('Recipe Lab: ')) {
      add('레시피', artist.substring('Recipe Lab: '.length));   // written by Recipe Lab+ into the camera's Photographer field
    } else {
      add('작가', artist);
    }
    add('촬영 시각', v('EXIF DateTimeOriginal') ?? v('Image DateTime'));
    add('카메라', [v('Image Make'), v('Image Model')].whereType<String>().join(' '));
    add('렌즈', v('EXIF LensModel'));
    add('조리개', _ratio(t['EXIF FNumber'], (x) => 'F${x.toStringAsFixed(x < 10 ? 1 : 0)}'));
    add('셔터', _ratio(t['EXIF ExposureTime'], (x) => x >= 1 ? '${x.toStringAsFixed(x < 10 ? 1 : 0)}"' : '1/${(1 / x).round()}'));
    add('ISO', v('EXIF ISOSpeedRatings') ?? v('EXIF PhotographicSensitivity'));
    add('노출 보정', _ratio(t['EXIF ExposureBiasValue'], (x) => '${x > 0 ? '+' : ''}${x.toStringAsFixed(1)} EV'));
    add('초점거리', _ratio(t['EXIF FocalLength'], (x) => '${x.round()} mm'));
    add('35mm 환산', v('EXIF FocalLengthIn35mmFilm') == null ? null : '${v('EXIF FocalLengthIn35mmFilm')} mm');
    add('측광', v('EXIF MeteringMode'));
    add('노출 모드', v('EXIF ExposureProgram'));
    add('화이트밸런스', v('EXIF WhiteBalance'));
    add('플래시', v('EXIF Flash'));
    final w = v('EXIF ExifImageWidth'), h = v('EXIF ExifImageLength');
    add('크기', w != null && h != null ? '$w × $h' : null);
    add('파일', '${(jpg.length / 1024 / 1024).toStringAsFixed(1)} MB${original ? '' : ' (미리보기)'}');
    return rows;
  }

  static String? _ratio(IfdTag? tag, String Function(double) fmt) {
    if (tag == null || tag.values.length == 0) return null;
    final x = tag.values.firstAsInt();
    try {
      final r = tag.values.toList().first;
      if (r is Ratio) return r.denominator == 0 ? null : fmt(r.numerator / r.denominator);
      return fmt(x.toDouble());
    } catch (_) {
      return null;
    }
  }
}
