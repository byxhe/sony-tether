import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'camera_client.dart';
import 'photo_store.dart';
import 'select_grid.dart';
import 'ui_parts.dart';

/// The photo library: a grid, like the phone's gallery. "Tether 사진" holds everything this phone received (shot
/// through Tether or brought in from the card); "SD 카드" is every shot on the camera's card, straight from it.
class GalleryPage extends StatefulWidget {
  final List<Received> photos; // the live list
  final ValueListenable<int> changes;
  final CameraClient? Function() client;
  final void Function(int index) openReceived;
  final Future<void> Function(PhotoEvent e, {required bool originals}) importOne;
  final Received? Function(PhotoEvent e) cachedPreview; // its preview, fetched in the background
  final int Function(PhotoEvent e) turnsFor; // quarter turns that stand a card shot upright as shown
  final void Function(PhotoEvent e) rotate;
  final int Function() cleanableCount; // originals safe here (gallery too) that are still on the card
  final Future<int> Function() cleanAll;
  final bool Function() autoClean;
  final Future<void> Function(bool on) setAutoClean;
  final List<PhotoEvent> Function() cardShots; // the card's last listing, kept on the phone
  final Future<void> Function(List<PhotoEvent> shots) deleteShots; // off the SD card (now, or when the camera connects)
  final Future<void> Function(List<Received> photos, bool alsoCard) deleteReceived; // off the phone (and the card)
  final Future<List<PhotoEvent>> Function() refreshCard; // a fresh listing (the kept one with the camera away)
  final Widget Function(PhotoEvent e) cardThumb;
  final Set<String> picks; // card shots chosen for their originals, kept until fetched
  final void Function(Iterable<String> keys, bool on) setPicks;
  final Future<void> Function() fetchPicks;
  final Widget Function() transferBar; // originals on their way: count, time left, cancel

  const GalleryPage({
    super.key,
    required this.photos,
    required this.changes,
    required this.client,
    required this.openReceived,
    required this.importOne,
    required this.cachedPreview,
    required this.turnsFor,
    required this.rotate,
    required this.cleanableCount,
    required this.cleanAll,
    required this.autoClean,
    required this.setAutoClean,
    required this.cardShots,
    required this.deleteShots,
    required this.deleteReceived,
    required this.refreshCard,
    required this.cardThumb,
    required this.picks,
    required this.setPicks,
    required this.fetchPicks,
    required this.transferBar,
  });

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  bool _card = false;
  /// the card's listing, always the app's current one: shots cleaned off the card leave it at once
  List<PhotoEvent> get _shots => widget.cardShots();
  bool _loading = false;
  String? _error;
  final Set<String> _picked = {}; // chosen in selection mode: card paths (SD 카드) or entry ids (Tether 사진)
  bool _selecting = false;
  double _pull = 0; // how far the grid was pulled down past its top

  /// card shots whose original is not on the phone yet (RAW-only shots have no JPEG to fetch)
  List<PhotoEvent> get _missing => [for (final e in _shots) if (!_imported(e) && e.jpg != null) e];

  Future<void> _fetch(List<PhotoEvent> shots) async {
    if (shots.isEmpty) return;
    // oldest first, so the newest shots finish last and land on top
    for (final e in shots.reversed) {
      await widget.importOne(e, originals: true);
    }
    if (mounted) {
      setState(() {
        _picked.clear();
        _selecting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('원본 ${shots.length}장을 받고 있어요. Tether 사진에 차례로 들어와요')));
    }
  }

  /// delete from the card the shots whose original is safe on the phone (and in the gallery, for the NAS)
  Future<void> _clean() async {
    final n = widget.cleanableCount();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('카메라에서 $n장 정리'),
        content: const Text('원본이 폰 사진첩에 있는 사진을 카메라 SD 카드에서 지워요. 폰에는 그대로 남아요.\n\n'
            'RAW가 있는 사진, 크기가 다른 사진, 보호된 사진은 남겨둬요. 지운 사진은 되돌릴 수 없어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('정리')),
        ],
      ),
    );
    if (ok != true) return;
    final deleted = await widget.cleanAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('SD 카드 정리 $deleted장 요청 · 카메라가 몇 초 뒤 지워요')));
    await _showCard(); // the card's list again
  }

  Future<void> _fetchAll() async {
    final todo = _missing;
    if (todo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('카메라의 사진 원본을 모두 받았어요')));
      return;
    }
    final minutes = (todo.length * 10 / 60).ceil();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('원본 ${todo.length}장 받기'),
        content: Text('장당 10초쯤 걸려서 약 $minutes분 걸려요. 받는 동안 카메라와 연결을 유지해주세요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('받기')),
        ],
      ),
    );
    if (ok == true) await _fetch(todo);
  }

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_changed);
  }

  @override
  void dispose() {
    widget.changes.removeListener(_changed);
    super.dispose();
  }

  /// can its original still be fetched (not here yet, has a JPEG)
  bool _canPick(PhotoEvent e) => !_imported(e) && e.jpg != null;


  List<PhotoEvent> get _selected => [for (final e in _shots) if (_picked.contains(e.key)) e];

  Future<void> _delete() async {
    final shots = _selected;
    if (shots.isEmpty) return;
    final online = widget.client() != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('SD 카드에서 ${shots.length}장 삭제'),
        content: Text('카메라 SD 카드에서 지워요. RAW가 있으면 RAW도 같이 지워져요.\n'
            '폰에 받아둔 원본은 그대로 남아요. 지운 사진은 되돌릴 수 없어요.'
            '${online ? '' : '\n\n카메라가 연결되어 있지 않아서, 연결되면 바로 지워요.'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xffff453a)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _picked.clear();
      _selecting = false;
    });
    await widget.deleteShots(shots);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _showCard() async {
    setState(() {
      if (!_card) {
        _picked.clear();
        _selecting = false;
      }
      _card = true;
      _error = null;
    });
    if (widget.client() == null) {
      if (_shots.isEmpty) setState(() => _error = '카메라와 한 번 연결되면 SD 카드 목록이 폰에 남아요');
      return;
    }
    setState(() => _loading = true);
    try {
      await widget.refreshCard();
    } catch (e) {
      if (mounted && _shots.isEmpty) setState(() => _error = 'SD 카드 목록을 못 읽었어요: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  /// picks still to fetch: on the card, original not here yet
  int get _pickCount => [for (final e in _shots) if (widget.picks.contains(e.key) && !_imported(e)) e].length;

  void _reserveOnly(List<PhotoEvent> shots) {
    _picked
      ..clear()
      ..addAll([for (final e in shots) e.key]);
    _reserve();
  }

  void _reserve() {
    final n = _picked.length;
    widget.setPicks(_picked, true);
    setState(() {
      _picked.clear();
      _selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$n장 받기 예약했어요. 카메라가 연결되면 받을지 물어볼게요')));
  }

  Received? _received(PhotoEvent e) {
    for (final p in widget.photos) {
      if (p.source == e.key) return p;
    }
    return null;
  }

  bool _imported(PhotoEvent e) => widget.photos.any((p) => p.source == e.key || (p.source == null && p.name == e.name));

  int _columns(BuildContext context) => (MediaQuery.sizeOf(context).width / 120).floor().clamp(3, 8);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: GestureDetector(
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
          },
          child: AppBar(
        backgroundColor: Colors.black,
        titleSpacing: 8,
        // the cover screen is narrow: the two tabs shrink rather than overflow next to the buttons
        title: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Row(mainAxisSize: MainAxisSize.min, children: [
          _segment('Tether 사진 ${widget.photos.length}', !_card, () => setState(() {
                if (_card) {
                  _picked.clear();
                  _selecting = false;
                }
                _card = false;
              })),
          const SizedBox(width: 8),
          _segment(_shots.isEmpty ? 'SD 카드' : 'SD 카드 ${_shots.length}', _card, _showCard),
          if (_loading) const Padding(padding: EdgeInsets.only(left: 10), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
        ])),
        actions: [
          if (_card && widget.client() == null && _shots.isNotEmpty)
            Center(child: Padding(padding: EdgeInsets.only(right: 4), child: Text('연결 안 됨', style: TextStyle(fontSize: 12, color: dim)))),
          if (!_card && widget.photos.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                _selecting = !_selecting;
                _picked.clear();
              }),
              child: Text(_selecting ? '취소' : '선택'),
            ),
          if (_card && _shots.isNotEmpty) ...[
            if (!_selecting && widget.client() != null && _pickCount > 0)
              TextButton(onPressed: () => widget.fetchPicks(), child: Text('예약 $_pickCount 받기')),
            TextButton(
              onPressed: () => setState(() {
                _selecting = !_selecting;
                _picked.clear();
              }),
              child: Text(_selecting ? '취소' : '선택'),
            ),
            if (!_selecting && widget.client() != null) TextButton(onPressed: _fetchAll, child: const Text('전체 원본')),
            if (!_selecting && widget.client() != null && widget.cleanableCount() > 0) TextButton(onPressed: _clean, child: Text('정리 ${widget.cleanableCount()}')),
          ],
          PopupMenuButton<String>(
            tooltip: '정리 설정',
            onSelected: (v) async {
              if (v == 'auto') await widget.setAutoClean(!widget.autoClean());
              if (v == 'clearPicks') widget.setPicks(List<String>.of(widget.picks), false);
              if (mounted) setState(() {});
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: 'auto',
                checked: widget.autoClean(),
                child: const Text('원본이 사진첩에 확인되면\n카메라에서 바로 자동 정리'),
              ),
              if (widget.picks.isNotEmpty) PopupMenuItem(value: 'clearPicks', child: Text('받기 예약 비우기 (${widget.picks.length})')),
            ],
          ),
        ],
      ))),
      // pulled down past the top (or the bar dragged down): back down to where it came from
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollStartNotification) _pull = 0;
          if (n is OverscrollNotification && n.overscroll < 0 && n.dragDetails != null) {
            _pull += -n.overscroll;
            if (_pull > 90 && !_selecting) {
              _pull = -1e9; // once
              Navigator.of(context).maybePop();
            }
          }
          return false;
        },
        child: _card ? _cardGrid(context) : _receivedGrid(context),
      ),
      bottomNavigationBar: !_card && _selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(children: [
                  Expanded(child: Text(_picked.isEmpty ? '사진을 누르거나 옆으로 쓸어서 고르세요' : '${_picked.length}장 선택', style: const TextStyle(fontSize: 14))),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xffff453a)),
                    onPressed: _picked.isEmpty ? null : _deleteReceived,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text(_picked.isEmpty ? '삭제' : '${_picked.length}장 삭제'),
                  ),
                ]),
              ),
            )
          : _card && _selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(children: [
                  Expanded(child: Text(_picked.isEmpty ? '사진을 눌러서 고르세요' : '${_picked.length}장 선택', style: const TextStyle(fontSize: 14))),
                  IconButton(
                    tooltip: 'SD 카드에서 삭제',
                    icon: const Icon(Icons.delete_outline, color: Color(0xffff6961)),
                    onPressed: _picked.isEmpty ? null : _delete,
                  ),
                  const SizedBox(width: 4),
                  Builder(builder: (_) {
                    final fetchable = [for (final e in _selected) if (_canPick(e)) e];
                    if (widget.client() == null) {
                      return FilledButton(
                        onPressed: fetchable.isEmpty ? null : () => _reserveOnly(fetchable),
                        child: Text(fetchable.isEmpty ? '받기 예약' : '${fetchable.length}장 받기 예약'),
                      );
                    }
                    return FilledButton(
                      onPressed: fetchable.isEmpty ? null : () => _fetch(fetchable),
                      child: Text(fetchable.isEmpty ? '원본 받기' : '${fetchable.length}장 원본 받기'),
                    );
                  }),
                ]),
              ),
            )
          : SafeArea(top: false, child: widget.transferBar()),
    );
  }

  Widget _segment(String label, bool on, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? accent.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? accent : const Color(0xff4a4a4e)),
          ),
          child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: on ? accent : dim)),
        ),
      );

  Widget _receivedGrid(BuildContext context) {
    final photos = widget.photos;
    if (photos.isEmpty) return Center(child: Text('아직 받은 사진이 없어요', style: TextStyle(color: dim)));
    return SelectGrid(
      itemCount: photos.length,
      columns: _columns(context),
      keyOf: (i) => photos[i].id,
      selected: _picked,
      selecting: _selecting,
      onSelecting: (on) => setState(() => _selecting = on),
      onChanged: () => setState(() {}),
      onOpen: widget.openReceived,
      tile: (_, i) {
        final p = photos[i];
        return Stack(fit: StackFit.expand, children: [
          RotatedBox(quarterTurns: p.thumbTurns, child: Image(image: p.thumb, fit: BoxFit.cover, gaplessPlayback: true)),
          if (p.favorite) const Positioned(right: 4, top: 4, child: Icon(Icons.favorite, size: 14, color: Color(0xffff4d6d))),
          if (p.rating > 0)
            Positioned(
              left: 4,
              bottom: 4,
              child: Text('★' * p.rating, style: const TextStyle(fontSize: 10, color: Color(0xffffcc00), shadows: [Shadow(blurRadius: 3)])),
            ),
          if (!p.original) const Positioned(right: 4, bottom: 4, child: Icon(Icons.cloud_download_outlined, size: 14, color: Colors.white70)),
          // "SD": still on the card too (auto clean-up off, a RAW+JPEG shot); the usual case, phone only, has no mark
          if (p.original && p.source != null && p.sourceJpg != null && !p.cleanedFromCard)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                child: const Text('SD', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
              ),
            ),
        ]);
      },
    );
  }

  /// delete the chosen "Tether 사진" from the phone (gallery copy too); those still on the card can go from it as well
  Future<void> _deleteReceived() async {
    final rs = [for (final p in widget.photos) if (_picked.contains(p.id)) p];
    if (rs.isEmpty) return;
    final onCard = rs.where((r) => r.sourceJpg != null && !r.cleanedFromCard).length;
    var alsoCard = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('폰에서 ${rs.length}장 삭제'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Tether 사진과 폰 사진첩(Tether 앨범)에서 지워요. 지운 사진은 되돌릴 수 없어요.'),
            if (onCard > 0) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: alsoCard,
                onChanged: (v) => set(() => alsoCard = v ?? false),
                title: Text('SD 카드에 남은 $onCard장도 지우기'),
              ),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xffff453a)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('삭제'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() {
      _picked.clear();
      _selecting = false;
    });
    await widget.deleteReceived(rs, alsoCard);
  }

  Widget _cardGrid(BuildContext context) {
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: TextStyle(color: dim))));
    final shots = _shots;
    if (shots.isEmpty) return const SizedBox();
    return SelectGrid(
      itemCount: shots.length,
      columns: _columns(context),
      keyOf: (i) => shots[i].key,
      selected: _picked,
      selecting: _selecting,
      onSelecting: (on) => setState(() => _selecting = on),
      onChanged: () => setState(() {}),
      onOpen: (i) => Navigator.of(context)
          .push(MaterialPageRoute<void>(
            builder: (_) => _CardShotPage(
              shots: shots,
              initial: i,
              client: widget.client,
              imported: _imported,
              picks: widget.picks,
              setPicks: widget.setPicks,
              delete: (e) => widget.deleteShots([e]),
              importOne: widget.importOne,
              cached: widget.cachedPreview,
              turnsFor: widget.turnsFor,
              rotate: widget.rotate,
            ),
          ))
          .then((_) => setState(() {})),
      tile: (_, i) {
        final e = shots[i];
        return Stack(fit: StackFit.expand, children: [
            widget.cardThumb(e),
            if (!_selecting && widget.picks.contains(e.key) && !_imported(e))
              Positioned(right: 3, top: 3, child: Icon(Icons.bookmark, size: 18, color: accent)),
            if (_received(e)?.original ?? false)
              const Positioned(right: 4, bottom: 4, child: Icon(Icons.check_circle, size: 16, color: Color(0xff4cd964)))
            else if (_imported(e))
              const Positioned(right: 4, bottom: 4, child: Icon(Icons.downloading, size: 16, color: Colors.white))
            else if (widget.cachedPreview(e) != null)
              const Positioned(right: 4, bottom: 4, child: Icon(Icons.visibility, size: 14, color: Colors.white70)),
            if (e.jpg == null)
              Positioned(
                left: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  color: Colors.black54,
                  child: const Text('RAW', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold)),
                ),
              ),
          ]);
      },
    );
  }
}

/// The card's shots, large and swipeable: each one's 1616 px preview (the phone's copy when it has one, else from
/// the camera), zoomable, upright, with the original's button below.
class _CardShotPage extends StatefulWidget {
  final List<PhotoEvent> shots;
  final int initial;
  final CameraClient? Function() client;
  final bool Function(PhotoEvent e) imported;
  final Set<String> picks;
  final void Function(Iterable<String> keys, bool on) setPicks;
  final Future<void> Function(PhotoEvent e) delete;
  final Future<void> Function(PhotoEvent e, {required bool originals}) importOne;
  final Received? Function(PhotoEvent e) cached;
  final int Function(PhotoEvent e) turnsFor;
  final void Function(PhotoEvent e) rotate;
  const _CardShotPage({
    required this.shots,
    required this.initial,
    required this.client,
    required this.imported,
    required this.picks,
    required this.setPicks,
    required this.delete,
    required this.importOne,
    required this.cached,
    required this.turnsFor,
    required this.rotate,
  });

  @override
  State<_CardShotPage> createState() => _CardShotPageState();
}

class _CardShotPageState extends State<_CardShotPage> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  final Set<String> _busy = {};
  final Map<int, TransformationController> _zoom = {};
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    for (final z in _zoom.values) {
      z.dispose();
    }
    super.dispose();
  }

  TransformationController _zoomFor(int i) => _zoom.putIfAbsent(i, () {
        final c = TransformationController();
        c.addListener(() {
          final z = c.value.getMaxScaleOnAxis() > 1.01;
          if (i == _index && z != _zoomed) setState(() => _zoomed = z);
        });
        return c;
      });

  Future<void> _import(PhotoEvent e) async {
    setState(() => _busy.add(e.key));
    await widget.importOne(e, originals: true);
    if (mounted) setState(() => _busy.remove(e.key));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.shots[_index];
    final done = widget.imported(e);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text('${e.name}   ${_index + 1} / ${widget.shots.length}', style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: '오른쪽으로 돌리기',
            icon: const Icon(Icons.rotate_right),
            onPressed: () => setState(() => widget.rotate(e)),
          ),
          IconButton(
            tooltip: 'SD 카드에서 삭제',
            icon: const Icon(Icons.delete_outline, color: Color(0xffff6961)),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text('${e.name} 삭제'),
                  content: const Text('카메라 SD 카드에서 지워요. RAW가 있으면 RAW도 같이 지워져요. 폰에 받아둔 원본은 남아요.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xffff453a)),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('삭제'),
                    ),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
              await widget.delete(e);
              if (context.mounted) Navigator.pop(context); // back to the grid, which no longer has it
            },
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
            itemCount: widget.shots.length,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (_, i) {
              final s = widget.shots[i];
              final cached = widget.cached(s);
              final c = widget.client();
              final img = cached != null
                  ? RotatedBox(quarterTurns: widget.turnsFor(s), child: Image(image: cached.image, fit: BoxFit.contain, gaplessPlayback: true))
                  : c == null
                  ? Center(child: Text('미리보기가 아직 폰에 없어요. 카메라와 연결되면 보여요', style: TextStyle(color: dim)))
                  : RotatedBox(
                      quarterTurns: widget.turnsFor(s),
                      child: Image.network('${c.cam.base}/preview?path=${Uri.encodeQueryComponent(s.preview ?? '')}',
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Center(child: Text('미리보기를 못 받았어요', style: TextStyle(color: dim)))),
                    );
              final z = _zoomFor(i);
              return GestureDetector(
                onDoubleTap: () => z.value = Matrix4.identity(),
                child: InteractiveViewer(transformationController: z, maxScale: 8, child: SizedBox.expand(child: img)),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                child: Text(done ? (widget.cached(e)?.original ?? true ? 'Tether 사진에 있어요 (원본)' : '원본 받는 중…') : widget.picks.contains(e.key) ? '받기 예약됨 · 연결되면 받아요' : '원본은 SD 카드에만 있어요',
                    style: const TextStyle(color: Color(0xffd0d0d0), fontSize: 13)),
              ),
              if (_busy.contains(e.key))
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              else if (!done && e.jpg != null && widget.client() != null)
                FilledButton(onPressed: () => _import(e), child: const Text('원본 받기'))
              else if (!done && e.jpg != null)
                widget.picks.contains(e.key)
                    ? OutlinedButton(onPressed: () => setState(() => widget.setPicks([e.key], false)), child: const Text('예약 취소'))
                    : FilledButton(onPressed: () => setState(() => widget.setPicks([e.key], true)), child: const Text('받기 예약')),
            ]),
          ),
        ),
      ]),
    );
  }
}
