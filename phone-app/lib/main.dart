import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:ndef_record/ndef_record.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'camera_client.dart';
import 'float_shutter.dart';
import 'gallery_page.dart';
import 'camera_settings.dart';
import 'live_assist.dart';
import 'live_full_page.dart';
import 'mpf.dart';
import 'photo_store.dart';
import 'review_page.dart';
import 'shoot_sheet.dart';
import 'ui_parts.dart';

void main() => runApp(const TetherApp());

class TetherApp extends StatelessWidget {
  const TetherApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppTheme>(
      valueListenable: appTheme,
      builder: (_, t, _) => MaterialApp(
        title: 'Tether',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          colorSchemeSeed: Colors.orange,
          useMaterial3: true,
          scaffoldBackgroundColor: Colors.black,
        ),
        home: const TetherHome(),
      ));
}

class TetherHome extends StatefulWidget {
  const TetherHome({super.key});
  @override
  State<TetherHome> createState() => _TetherHomeState();
}

class _TetherHomeState extends State<TetherHome> with WidgetsBindingObserver {
  CameraClient? _client;
  String _status = '카메라 찾는 중...';
  bool _connected = false;
  String _model = '';
  String _camApp = '0';
  bool _liveOn = true;
  bool _autoSave = true;
  StreamSubscription<Uint8List>? _liveSub;
  Uint8List? _frame;
  Size _frameSize = const Size(640, 424);
  int _frames = 0;
  double _fps = 0;
  DateTime _fpsWindow = DateTime.now();

  final PhotoStore _store = PhotoStore();
  List<Received> _photos = [];
  final ValueNotifier<int> _photosChanged = ValueNotifier(0);
  Received? _selected; // a shot picked from the strip; null = newest / live view
  /// "Tether 사진": shots whose original is here or on its way. Preview-only shots (fetched in the background for
  /// browsing the card) stay out of it. Kept as one list object, refilled on every change, for the pages holding it.
  final List<Received> _visible = [];
  String? _previewSync; // "12 / 40" while card previews download in the background
  int _originalsActive = 0;
  bool _cardView = false; // the strip shows every shot on the camera's card instead of the received ones
  List<PhotoEvent> _cardShots = [];
  PhotoEvent? _cardPick;
  bool _cardLoading = false;
  final Set<String> _originalQueued = {};
  Future<void> _originals = Future<void>.value(); // originals download one at a time, after their previews

  Map<String, dynamic>? _exposure;
  Map<String, dynamic>? _job;

  final AssistOptions _assist = AssistOptions();
  // the camera's Fn settings (Tether Cam 0.15+): also a notifier, so an open sheet follows changes made on the camera
  final ValueNotifier<Map<String, dynamic>?> _settings = ValueNotifier(null);
  final ValueNotifier<Uint8List?> _liveFrame = ValueNotifier(null); // for the full-screen live view
  final ValueNotifier<Analysis?> _liveAnalysis = ValueNotifier(null);
  final LiveAnalyzer _analyzer = LiveAnalyzer();
  Analysis? _analysis;
  Offset? _focusMark; // 0..1 within the live image
  Timer? _focusMarkTimer;

  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    appTheme.addListener(_themeChanged);
    _photosChanged.addListener(_refreshVisible);
    WidgetsBinding.instance.addObserver(this);
    _init();
    // reader mode needs a resumed activity: start it once the first frame is up, not from initState
    WidgetsBinding.instance.addPostFrameCallback((_) => _startNfc());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    debugPrint('tether: lifecycle $state (connected=$_connected)');
    if (state == AppLifecycleState.resumed) {
      _bgSince = null;
      _startNfc();
      _checkGallery(); // the user may have deleted copies in the gallery meanwhile
      _keepAlive();
      if (_liveOn && _connected) _startLive();
    }
    if (state == AppLifecycleState.paused) {
      _bgSince = DateTime.now();
      _stopNfc();
      _stopLive(); // nobody is looking: no frames over the air, shots and originals keep coming
    }
  }

  // ------------------------------------------------------------ background: the link stays up (foreground service)
  DateTime? _bgSince; // when the app went to the background; null while on screen
  bool _keepingAlive = false;

  /// start or refresh the "Tether" notification service that keeps the app and Wi-Fi awake in the background
  void _keepAlive() {
    final text = _connected ? '${_model.isEmpty ? '카메라' : _modelName} 연결됨 · 사진을 받고 있어요' : '카메라를 찾고 있어요';
    _keepingAlive = true;
    _gallery.invokeMethod<bool>('keepAlive', {'on': true, 'text': text}).catchError((_) => false);
  }

  void _keepAliveOff() {
    if (!_keepingAlive) return;
    _keepingAlive = false;
    _gallery.invokeMethod<bool>('keepAlive', {'on': false}).catchError((_) => false);
  }

  // ------------------------------------------------------------ NFC: touching the camera while the app is open reconnects
  bool _nfcOn = false;

  Future<void> _startNfc({int attempt = 0}) async {
    if (_nfcOn || _disposed) return;
    try {
      if (await NfcManager.instance.checkAvailability() != NfcAvailability.enabled) return;
      _nfcOn = true;
      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443, NfcPollingOption.iso18092},
        onDiscovered: (tag) async {
          final msg = NdefAndroid.from(tag)?.cachedNdefMessage;
          final sony = msg?.records.any((r) =>
                  r.typeNameFormat == TypeNameFormat.media && String.fromCharCodes(r.type) == 'application/x-sony-pmm') ??
              false;
          if (!sony) return;
          HapticFeedback.mediumImpact();
          _set(() => _status = 'NFC: 카메라 다시 연결하는 중...');
          _client?.close(); // the connect loop finds the camera again straight away
        },
      );
    } catch (err) {
      _nfcOn = false;
      if (attempt < 5) {
        Future<void>.delayed(const Duration(milliseconds: 800), () => _startNfc(attempt: attempt + 1));
      } else {
        _set(() => _status = 'NFC를 켜지 못했어요: $err');
      }
    }
  }

  Future<void> _stopNfc() async {
    if (!_nfcOn) return;
    _nfcOn = false;
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    appTheme.value = AppTheme.byId(p.getString('theme'));
    _autoSave = p.getBool('autoSave') ?? true;
    _liveOn = false; // always start on the photos, not live view
    _assist
      ..grid = p.getBool('grid') ?? false
      ..histogram = p.getBool('histogram') ?? false
      ..peaking = p.getBool('peaking') ?? false
      ..zebra = p.getBool('zebra') ?? false
      ..waveform = p.getBool('waveform') ?? false
      ..vectorscope = p.getBool('vectorscope') ?? false
      ..colors = p.getString('colors') ?? ''
      ..mask = p.getString('mask') ?? '';
    _autoClean = p.getBool('autoClean') ?? true; // shots go off the card once the phone holds them
    await _gallery.invokeMethod<int>('tidyNames').catchError((_) => 0); // older copies named <time>_DSC….jpg
    final saved = await _store.open();
    for (final r in saved) {
      if (!r.original && r.cardSize > 0) r.wanted = true; // its original was here once (an earlier build lost track of it)
    }
    _float.load();
    _picks.addAll(p.getStringList('picks') ?? const []);
    for (final line in p.getStringList('cardDeletes') ?? const <String>[]) {
      final bar = line.indexOf('|');
      if (bar > 0) _cardDeletes[line.substring(bar + 1)] = int.tryParse(line.substring(0, bar)) ?? 0;
    }
    final card = await _store.loadCardList();
    _set(() {
      _photos = saved;
      _cardShots = card;
    });
    _photosChanged.value++;
    _checkGallery();
    await _restoreFromGallery();
    // thumbnails: originals that came without a preview get one cut from the original, once
    _store.fillPreviews(_photos).then((changed) async {
      // the order: EXIF shooting times for every original (entries from before were sorted by the camera app's clock)
      final reordered = await _store.fillTimes(_photos);
      if (!changed && !reordered) return;
      _store.save(_photos);
      _changed();
    });
    _keepAlive();
    _readCutouts();
    _connectLoop();
  }

  @override
  void dispose() {
    appTheme.removeListener(_themeChanged);
    _disposed = true;
    _keepAliveOff();
    WidgetsBinding.instance.removeObserver(this);
    _stopNfc();
    _liveSub?.cancel();
    _client?.close();
    super.dispose();
  }

  void _set(VoidCallback f) {
    if (!_disposed && mounted) setState(f);
  }

  // ------------------------------------------------------------ connection
  // where the camera's event stream left off, so a reconnect gets the shots taken while it was cut
  int? _evSeq;
  String? _evBoot;

  Future<void> _connectLoop() async {
    final prefs = await SharedPreferences.getInstance();
    while (!_disposed) {
      _set(() => _status = '카메라 찾는 중...');
      CameraAddress? cam;
      final host = prefs.getString('lastHost');
      if (host != null) cam = await Discovery.probe(host);
      cam ??= await Discovery.find();
      if (cam == null) {
        _set(() => _status = '카메라를 못 찾았어요. 카메라에서 Tether Cam을 켜고 폰 핫스팟에 연결하세요.');
        final bg = _bgSince;
        if (bg != null && DateTime.now().difference(bg) > const Duration(minutes: 3)) {
          _keepAliveOff(); // in the background with no camera for a while: let the phone sleep
        }
        // in the background, look less often: the sweep of the subnet costs battery
        await Future<void>.delayed(Duration(seconds: bg == null ? 2 : 10));
        continue;
      }
      await prefs.setString('lastHost', cam.host);
      _client?.close();
      final client = CameraClient(cam);
      _client = client;
      _set(() {
        _connected = true;
        _model = cam!.model;
        _status = '${cam.model.startsWith('ILCE-') ? 'α${cam.model.substring(5)}' : cam.model} 연결됨';
      });
      if (_liveOn && _bgSince == null) _startLive();
      _keepAlive();
      client.exposure().then((x) => _set(() => _exposure = x)).catchError((_) {});
      client.command('/job').then((j) => _set(() => _job = j)).catchError((_) {});
      client.list(limit: 2000).then((shots) async {
        await _sendCardDeletes(); // deletes made with the camera away
        _setCardShots(shots);
        _offerPicks();
        return _syncPreviews(client, shots);
      }).catchError((_) {});
      try {
        await for (final e in client.events(after: _evSeq, boot: _evBoot)) {
          final seq = (e['seq'] as num?)?.toInt();
          if (seq != null) _evSeq = seq;
          switch (e['type']) {
            case 'photo':
              _shootTimeout?.cancel();
              _setShooting(false);
              _onPhoto(PhotoEvent.fromJson(e));
            case 'exposure':
              _set(() => _exposure = e);
            case 'settings':
              _settings.value = e;
            case 'job':
              _set(() => _job = e);
            case 'hello':
              final boot = e['boot'] as String?;
              if (boot != _evBoot) _evSeq = null; // another run of the camera app: its numbering starts over
              _evBoot = boot;
              _set(() => _camApp = e['app'] as String? ?? '0');
              if (!_older(_camApp, '0.15.0')) {
                client.command('/settings').then((x) {
                  if (x['type'] == 'settings') _settings.value = x;
                }).catchError((_) {});
              }
              if (_older(e['app'] as String? ?? '0', '0.5.0')) {
                _set(() => _status = '카메라 앱을 업데이트해주세요 (${e['app']} → 0.5.0)');
              }
          }
        }
        debugPrint('tether: events stream closed by the camera');
      } catch (err) {
        debugPrint('tether: events stream ended: $err');
      }
      _stopLive();
      _set(() {
        _connected = false;
        _exposure = null;
        _job = null;
        _settings.value = null;
        _status = '연결이 끊겼어요. 다시 연결하는 중...';
      });
      if (_keepingAlive) _keepAlive();
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  static bool _older(String v, String than) {
    final a = v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final b = than.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  // ------------------------------------------------------------ live view
  void _startLive() {
    final c = _client;
    if (c == null || _liveSub != null) return;
    _liveSub = c.live().listen((f) {
      _frames++;
      final now = DateTime.now();
      final ms = now.difference(_fpsWindow).inMilliseconds;
      if (ms >= 1000) {
        _fps = _frames * 1000 / ms;
        _frames = 0;
        _fpsWindow = now;
      }
      _set(() => _frame = f);
      _liveFrame.value = f;
      if (_assist.needsAnalysis) {
        _analyzer.analyze(f, _assist).then((a) {
          if (a != null) {
            _set(() {
              _analysis = a;
              _liveAnalysis.value = a;
              _frameSize = Size(a.width.toDouble(), a.height.toDouble());
            });
          }
        });
      }
    }, onError: (_) => _liveSub = null, onDone: () => _liveSub = null, cancelOnError: true);
  }

  void _stopLive() {
    _liveSub?.cancel();
    _liveSub = null;
  }

  Future<void> _toggleLive() async {
    _set(() => _liveOn = !_liveOn);
    (await SharedPreferences.getInstance()).setBool('liveOn', _liveOn);
    if (_liveOn) {
      _startLive();
    } else {
      _stopLive();
      _set(() => _frame = null);
    }
  }

  Future<void> _toggleAssist(String key) async {
    _set(() {
      switch (key) {
        case 'grid':
          _assist.grid = !_assist.grid;
        case 'histogram':
          _assist.histogram = !_assist.histogram;
        case 'peaking':
          _assist.peaking = !_assist.peaking;
        case 'zebra':
          _assist.zebra = !_assist.zebra;
        case 'waveform':
          _assist.waveform = !_assist.waveform;
        case 'vectorscope':
          _assist.vectorscope = !_assist.vectorscope;
        case 'false':
        case 'el':
          _assist.colors = _assist.colors == key ? '' : key; // one colour map at a time
        case 'mask':
          final m = AssistOptions.masks;
          _assist.mask = m[(m.indexOf(_assist.mask) + 1) % m.length];
      }
      if (!_assist.needsAnalysis) _analysis = null;
    });
    final p = await SharedPreferences.getInstance();
    p.setBool('grid', _assist.grid);
    p.setBool('histogram', _assist.histogram);
    p.setBool('peaking', _assist.peaking);
    p.setBool('zebra', _assist.zebra);
    p.setBool('waveform', _assist.waveform);
    p.setBool('vectorscope', _assist.vectorscope);
    p.setString('colors', _assist.colors);
    p.setString('mask', _assist.mask);
  }

  Future<void> _tapFocus(Offset local, Size box) async {
    final r = containRect(_frameSize, box);
    if (!r.contains(local) || _client == null) return;
    final x = (local.dx - r.left) / r.width, y = (local.dy - r.top) / r.height;
    _focusMarkTimer?.cancel();
    _set(() => _focusMark = Offset(x, y));
    _focusMarkTimer = Timer(const Duration(milliseconds: 1200), () => _set(() => _focusMark = null));
    await _focusAt(x, y);
  }

  /// focus at (x, y), each 0..1 across the live frame
  Future<void> _focusAt(double x, double y) async {
    if (_client == null) return;
    try {
      final res = await _client!.command('/focus', {'x': x.toStringAsFixed(3), 'y': y.toStringAsFixed(3)});
      if (res['error'] != null) _set(() => _status = '터치 초점 실패: ${res['error']}');
    } catch (err) {
      _set(() => _status = '터치 초점 실패: $err');
    }
  }

  // ------------------------------------------------------------ photos
  void _refreshVisible() {
    _visible
      ..clear()
      ..addAll(_photos.where((p) => p.original || p.wanted || _originalQueued.contains(p.id)));
  }

  void _changed() => _photosChanged.value++;

  Received? _byKey(String key) {
    for (final p in _photos) {
      if (p.source == key) return p;
    }
    return null;
  }

  /// on connecting: every shot on the card without a preview here gets one, newest first, in the background.
  /// Previews are for browsing only; originals still go first, so this waits while one is downloading.
  bool _syncing = false;

  Future<void> _syncPreviews(CameraClient c, List<PhotoEvent> onCard) async {
    if (_syncing) return;
    _syncing = true;
    try {
      await _syncPreviewsNow(c, onCard);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncPreviewsNow(CameraClient c, List<PhotoEvent> all) async {
    await _forgetGone(all);
    // originals still owed (a drop mid-transfer, an app restart): fetch them again, oldest first
    final keys = {for (final e in all) e.key};
    for (final r in _photos.reversed.toList()) {
      if (r.wanted && !r.original && keys.contains(r.source)) _fetchLater(r);
    }
    // auto clean-up also catches up on connecting: shots whose original arrived while it was off or failed
    await _checkGallery();
    final why = <String, int>{};
    for (final r in _photos) {
      if (r.original && !_cleanable(r)) why[_whyNotCleanable(r)] = (why[_whyNotCleanable(r)] ?? 0) + 1;
    }
    _cleanLog('on connect: ${_photos.length} shots, ${_cleanables.length} to clean (auto ${_autoClean ? 'on' : 'off'}), not: $why');
    if (_autoClean && _cleanables.isNotEmpty) await _cleanCard(_cleanables, quiet: true);
    final onCard = all.take(300).toList();
    // shots received before the camera sent orientations: take it from the card now
    var fixed = false;
    for (final e in onCard) {
      final r = _byKey(e.key);
      if (r != null && r.orientation != e.rot) {
        r.orientation = e.rot;
        fixed = true;
      }
    }
    if (fixed) {
      _store.save(_photos);
      _changed();
    }
    final todo = [for (final e in onCard) if (e.preview != null && _byKey(e.key) == null && !_legacyHas(e)) e];
    final total = todo.length, retried = <String>{};
    var done = 0;
    // two at a time: the camera cuts the next preview out while the last one is on the air
    Future<void> worker() async {
      while (todo.isNotEmpty) {
        while (_originalsActive > 0 && identical(_client, c)) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (!identical(_client, c) || _disposed || todo.isEmpty) return;
        final e = todo.removeAt(0);
        if (_byKey(e.key) == null) await _onPhoto(e, original: false, live: false);
        if (_byKey(e.key) == null && retried.add(e.key)) {
          todo.add(e); // the card was busy: once more at the end
        } else {
          done++;
        }
        _set(() => _previewSync = '$done / $total');
      }
    }

    await Future.wait([worker(), worker()]);
    _set(() => _previewSync = null);
  }

  /// against the whole card: previews of shots deleted from it go (files too); originals stay, marked "not on the card"
  Future<void> _forgetGone(List<PhotoEvent> all) async {
    final partial = all.length >= 2000; // only part of the card listed: cannot tell what is gone
    final keys = {for (final e in all) e.key};
    var changed = false;
    // originals received before sizes were recorded: take the card's size when the phone's copy matches it
    final sizes = {for (final e in all) e.key: e.jpgSize};
    for (final r in _photos) {
      final cs = sizes[r.source];
      if (r.original && r.cardSize == 0 && cs != null && cs > 0) {
        try {
          if (File(r.originalPath!).lengthSync() == cs) {
            r.cardSize = cs;
            changed = true;
          }
        } catch (_) {}
      }
    }
    if (!partial) {
      final byName = <String, List<PhotoEvent>>{};
      for (final e in all) {
        if (e.jpg != null) (byName[e.name.toLowerCase()] ??= []).add(e);
      }
      for (final r in _photos) {
        if (!r.original) continue;
        // marked done once the camera said "queued", yet still on the card: the camera lost the request (a full
        // camera storage dropped its queue): it goes back to the clean-up list
        if (r.source != null && r.cleanedFromCard && keys.contains(r.source)) {
          _cleanLog('${r.name}: still on the card after a clean-up request, asking again');
          r.cleanedFromCard = false;
          changed = true;
        }
        // brought back from the gallery without its card path: the card's shot of that name and exact size is it
        if (r.source == null && r.sourceJpg == null) {
          final size = r.cardSize > 0 ? r.cardSize : _fileSize(r.originalPath);
          final same = [for (final e in byName[r.name.toLowerCase()] ?? const <PhotoEvent>[]) if (e.jpgSize > 0 && e.jpgSize == size) e];
          if (same.length == 1) {
            r.source = same.first.key;
            r.sourceJpg = same.first.jpg;
            r.cardSize = size;
            r.hasRaw = same.first.raw != null;
            r.cleanedFromCard = false;
            _cleanLog('${r.name}: matched to the card (${same.first.jpg}, $size bytes)');
            changed = true;
          }
        }
      }
    }
    for (final r in List<Received>.of(_photos)) {
      if (partial || r.source == null || keys.contains(r.source)) continue;
      if (!r.original && !_originalQueued.contains(r.id)) {
        await _store.remove(_photos, r);
        changed = true;
      } else if (r.original && !r.cleanedFromCard) {
        r.cleanedFromCard = true;
        changed = true;
      }
    }
    if (changed) {
      _store.save(_photos);
      _changed();
    }
  }

  /// originals in the gallery's Tether album that the list lost (older builds kept only the newest 300): back in
  Future<void> _restoreFromGallery() async {
    List<Map<Object?, Object?>> items;
    try {
      items = (await _gallery.invokeMethod<List<Object?>>('savedItems') ?? const []).cast<Map<Object?, Object?>>();
    } catch (_) {
      return;
    }
    final known = {for (final p in _photos) p.name.toLowerCase()};
    var added = 0;
    for (final it in items) {
      final file = '${it['name']}';
      final path = it['path'] as String?;
      final dot = file.lastIndexOf('.');
      if (path == null || dot <= 0 || !file.toLowerCase().endsWith('.jpg')) continue;
      final name = file.substring(0, dot);
      if (!known.add(name.toLowerCase())) continue;
      final taken = (it['taken'] as num?)?.toInt() ?? 0;
      final size = (it['size'] as num?)?.toInt() ?? 0;
      if (!_readable(path, size)) continue;
      _photos.add(Received(name: name, id: '${taken}_$name', hasRaw: false, previewMs: 0, originalPath: path, takenAt: taken, cardSize: size, saved: true));
      added++;
    }
    if (added == 0) return;
    _photos.sort((a, b) => b.sortTime.compareTo(a.sortTime));
    await _store.save(_photos);
    _changed();
  }

  // ------------------------------------------------------------ one copy only: gallery check, card clean-up
  bool _autoClean = false;

  /// which received originals still have their copy in the gallery (Pictures/Tether)
  Future<void> _checkGallery() async {
    List<String> names;
    try {
      names = (await _gallery.invokeMethod<List<Object?>>('savedNames') ?? const []).cast<String>();
    } catch (_) {
      return;
    }
    var changed = false;
    bool listed(Received r) => names.any((n) => n.toLowerCase().startsWith(r.name.toLowerCase()) && n.toLowerCase().endsWith('.jpg'));
    for (final r in List<Received>.of(_photos)) {
      if (!r.saved) {
        // a gallery copy the media list did not show yet (it indexes new files a moment later): saved after all
        if (r.original && listed(r)) {
          r.saved = true;
          changed = true;
          continue;
        }
        // an original the gallery holds but this list lost (an earlier build misread it as deleted): take it back
        if (!r.original && r.cardSize > 0 && listed(r)) {
          final path = await _gallery.invokeMethod<String>('savedPath', {'name': r.name}).catchError((_) => null);
          if (path != null && _readable(path, r.cardSize)) {
            r.originalPath = path;
            r.saved = true;
            changed = true;
          }
        }
        continue;
      }
      final inGallery = r.originalPath != null && !_store.owns(r.originalPath!);
      final there = listed(r); // the phone's media list, not a file check (direct paths can be refused)
      if (there) {
        if (!inGallery && await _adoptGalleryCopy(r)) changed = true; // received before: free the app's duplicate
        continue;
      }
      changed = true;
      r.saved = false;
      r.favorite = false;
      if (inGallery) {
        // the only original was the gallery's: the shot leaves "Tether 사진"; its preview stays while the card has it
        r.originalPath = null;
        if (r.cleanedFromCard || r.previewPath == null) await _store.remove(_photos, r);
      }
    }
    if (changed) {
      _store.save(_photos);
      _changed();
    }
  }

  /// safe to delete from the card: the original is here, in the gallery, received whole, JPG only, still on the card
  /// why a shot is not deleted from the card (for the log)
  String _whyNotCleanable(Received r) => [
        if (!r.original) 'no original',
        if (!r.saved) 'not in the gallery',
        if (r.cleanedFromCard) 'already cleaned',
        if (r.hasRaw) 'has RAW',
        if (r.sourceJpg == null) 'no card path',
        if (r.cardSize <= 0) 'no card size',
      ].join(', ');

  /// clean-up decisions, to logcat (tag "flutter"): adb logcat -s flutter | grep tether-clean
  void _cleanLog(String s) => debugPrint('tether-clean: $s');

  static int _fileSize(String? path) {
    if (path == null) return 0;
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 0;
    }
  }

  bool _cleanable(Received r) =>
      r.original && r.saved && !r.cleanedFromCard && !r.hasRaw && r.sourceJpg != null && r.cardSize > 0;

  List<Received> get _cleanables => [for (final r in _photos) if (_cleanable(r)) r];

  /// delete these shots from the camera's card; answers how many went
  Future<int> _cleanCard(List<Received> items, {bool quiet = false}) async {
    final c = _client;
    if (c == null || items.isEmpty) return 0;
    await _checkGallery(); // right before deleting: the gallery copy must really be there
    var deleted = 0, kept = 0;
    final gone = <String>{};
    for (final r in items) {
      if (!_cleanable(r)) {
        _cleanLog('${r.name}: not sent (${_whyNotCleanable(r)})');
        kept++;
        continue;
      }
      try {
        final res = await c.deleteFromCard(r.sourceJpg!, r.cardSize);
        _cleanLog('${r.name}: /delete ${r.sourceJpg} ${r.cardSize} -> $res');
        if (res['deleted'] == true || res['skipped'] == 'missing') {
          // "queued" is a promise, not a deletion: marked done here, but the card listing puts it back on the list if
          // the shot is still there next time (see _forgetGone)
          r.cleanedFromCard = true;
          gone.add(r.sourceJpg!);
          deleted++;
        } else {
          if (res['skipped'] == 'raw') r.hasRaw = true; // kept on the card for good
          kept++;
        }
      } catch (err) {
        _cleanLog('${r.name}: /delete failed: $err');
        kept++;
      }
    }
    if (gone.isNotEmpty) {
      _cardGone.addAll(gone);
      _setCardShots(_cardShots); // off the card (in a moment): off the list now
    }
    _store.save(_photos);
    _changed();
    if (!quiet || kept > 0) {
      _set(() => _status = 'SD 카드 정리 $deleted장 요청 · 카메라가 몇 초 뒤 지워요${kept > 0 ? ' · $kept장은 남겨뒀어요 (RAW·크기 불일치·보호)' : ''}');
    }
    return deleted;
  }

  Future<void> _setAutoClean(bool on) async {
    _set(() => _autoClean = on);
    (await SharedPreferences.getInstance()).setBool('autoClean', on);
    if (on && _cleanables.isNotEmpty) await _cleanCard(_cleanables);
  }

  /// entries from before card paths were recorded: matched by name
  bool _legacyHas(PhotoEvent e) => _photos.any((p) => p.source == null && p.name == e.name);

  Future<void> _onPhoto(PhotoEvent e, {bool original = true, bool live = true}) async {
    final c = _client;
    if (c == null) return;
    final existing = _byKey(e.key);
    if (existing != null) {                     // its preview is here already: only the original can be missing
      if (original && !existing.original) _fetchLater(existing);
      return;
    }
    final sw = Stopwatch()..start();
    final id = '${DateTime.now().millisecondsSinceEpoch}_${e.name}';
    // a shot just taken: the phone's clock (the camera app's is unreliable); an import from the card: the card's time.
    // The original's EXIF time replaces either once it arrives.
    final takenAt = live ? wallClockNow() : (e.t > 0 ? e.t : wallClockNow());
    if (original && e.jpg != null) _originalQueued.add(id); // in "Tether 사진" from its first frame
    Received? r;
    if (e.preview != null) {
      try {
        final pv = await c.preview(e.preview!);
        r = Received(name: e.name, id: id, hasRaw: e.raw != null, previewMs: sw.elapsedMilliseconds,
            source: e.key, sourceJpg: e.jpg, takenAt: takenAt, orientation: e.rot, wanted: original);
        r.previewPath = await _store.write(id, '_preview.jpg', pv);
        _add(r);
      } catch (_) {}
    }
    if (e.jpg == null) {
      if (r == null) _set(() => _status = '${e.name}: RAW만 찍혀서 미리보기를 못 받았어요.');
      return;
    }
    if (!original) return; // preview only: the original on request
    _originalQueued.add(id);
    _queueOriginal(c, e, id, r);
  }

  /// what the original of [r] is doing, for the review panel: '' nothing to do, '받기', '대기 중', '받는 중 40%'
  String _originalState(Received r) {
    if (r.original || r.sourceJpg == null) return '';
    if (!_originalQueued.contains(r.id)) return _connected ? '받기' : (r.wanted ? '원본 대기 · 카메라에 연결되면 받아요' : '카메라 연결 후 받을 수 있어요');
    return r.progress > 0 ? '받는 중 ${(r.progress * 100).round()}%' : '대기 중';
  }

  /// previews still waiting for their original
  List<Received> get _previewOnly =>
      [for (final p in _photos) if (!p.original && p.sourceJpg != null && !_originalQueued.contains(p.id)) p];

  /// every preview-only shot's original, oldest first
  void _fetchAllOriginals() {
    for (final r in _previewOnly.reversed) {
      _fetchLater(r);
    }
  }

  /// the original of a shot brought in as a preview only
  void _fetchLater(Received r) {
    final c = _client;
    if (c == null || r.sourceJpg == null || _originalQueued.contains(r.id)) return;
    r.wanted = true;
    _set(() => _originalQueued.add(r.id));
    _changed();
    _queueOriginal(c, PhotoEvent(r.name, jpg: r.sourceJpg), r.id, r);
  }

  /// into the list at its place by shooting time (newest first)
  void _add(Received r) {
    var at = 0;
    while (at < _photos.length && _photos[at].sortTime >= r.sortTime) {
      at++;
    }
    _set(() => _photos.insert(at, r));
    _changed();
    _store.save(_photos);
  }

  // ------------------------------------------------------------ originals queue: count, time left, cancel
  int _batchTotal = 0, _batchDone = 0, _cancelGen = 0;
  double _currentProgress = 0;
  final List<int> _recentMs = []; // the last few originals' transfer times, for the estimate
  final ValueNotifier<int> _xfer = ValueNotifier(0);

  void _queueOriginal(CameraClient c, PhotoEvent e, String id, Received? item) {
    final gen = _cancelGen;
    _batchTotal++;
    _xfer.value++;
    _originals = _originals.then((_) async {
      if (gen != _cancelGen) return;
      await _fetchOriginal(c, e, id, item, gen);
      if (gen != _cancelGen) return;
      _batchDone++;
      _currentProgress = 0;
      if (_batchDone >= _batchTotal) _batchDone = _batchTotal = 0;
      _xfer.value++;
    });
  }

  /// stop the originals still coming: the one on the air is dropped, the rest never start; previews stay
  void _cancelOriginals() {
    final n = _batchTotal - _batchDone;
    _cancelGen++;
    _set(() {
      for (final p in _photos) {
        if (!p.original && _originalQueued.contains(p.id)) {
          p.wanted = false;
          p.progress = 0;
        }
      }
      _originalQueued.removeWhere((id) => !_photos.any((p) => p.id == id && p.original));
      _batchTotal = _batchDone = 0;
      _currentProgress = 0;
      _status = '원본 받기를 취소했어요 ($n장)';
    });
    _store.save(_photos);
    _changed();
    _xfer.value++;
  }

  String _eta(double ms) {
    final s = (ms / 1000).round();
    return s < 60 ? '약 $s초' : '약 ${s ~/ 60}분 ${s % 60}초';
  }

  /// "원본 3 / 10 · 약 1분 20초 남음 [취소]" while originals are on their way. [compact]: the top bar's status line
  /// (the main screen keeps the photo clear); otherwise a full-width bar (the gallery's bottom).
  Widget _transferBar({bool compact = false}) => ValueListenableBuilder<int>(
        valueListenable: _xfer,
        builder: (_, _, _) {
          if (_batchTotal == 0) return const SizedBox.shrink();
          final avg = _recentMs.isEmpty ? 10000 : _recentMs.reduce((a, b) => a + b) / _recentMs.length;
          final left = (_batchTotal - _batchDone - _currentProgress) * avg;
          final row = Row(children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, value: (_batchDone + _currentProgress) / _batchTotal),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text('원본 ${_batchDone + 1} / $_batchTotal · ${_eta(left)} 남음',
                  style: const TextStyle(fontSize: 12, color: Color(0xffd0d0d0)), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: _cancelOriginals,
              child: const Text('취소'),
            ),
          ]);
          return compact ? row : Container(color: cardBg, padding: const EdgeInsets.fromLTRB(14, 2, 4, 2), child: row);
        },
      );

  /// the top bar's status: originals on their way, else card previews coming in, else the last message
  Widget _statusLine() => ValueListenableBuilder<int>(
        valueListenable: _xfer,
        builder: (_, _, _) {
          if (_batchTotal > 0) return _transferBar(compact: true);
          final text = _previewSync != null ? '카메라 미리보기 $_previewSync' : _status;
          return Text(text, style: const TextStyle(fontSize: 13, color: Color(0xffd0d0d0)), maxLines: 1, overflow: TextOverflow.ellipsis);
        },
      );

  Future<void> _fetchOriginal(CameraClient c, PhotoEvent e, String id, Received? r, int gen) async {
    final sw = Stopwatch()..start();
    _originalsActive++;
    try {
      final file = _store.fileFor(id, '.jpg');
      final got = await c.downloadTo(e.jpg!, file, cancelled: () => gen != _cancelGen, progress: (got, total) {
        if (total <= 0) return;
        _currentProgress = got / total;
        _xfer.value++;
        if (r != null) _set(() => r.progress = got / total);
      });
      final item = r ??
          Received(name: e.name, id: id, hasRaw: e.raw != null, previewMs: sw.elapsedMilliseconds, source: e.key, sourceJpg: e.jpg,
              takenAt: e.t > 0 ? e.t : DateTime.now().millisecondsSinceEpoch, orientation: e.rot);
      item.originalPath = file.path;
      item.originalMs = sw.elapsedMilliseconds;
      _recentMs.add(sw.elapsedMilliseconds);
      if (_recentMs.length > 5) _recentMs.removeAt(0);
      item.cardSize = got;
      if (r == null) {
        _add(item);
      } else {
        _photosChanged.value++;
        _store.save(_photos);
      }
      if (_autoSave) await _save(item);
      if (item.previewPath == null && await _store.fillPreviews([item])) {
        _store.save(_photos);
        _changed();
      }
      if (await _store.fillTimes([item])) {
        _photos.sort((a, b) => b.sortTime.compareTo(a.sortTime)); // its place by the EXIF shooting time
        _store.save(_photos);
        _changed();
      }
      if (_autoClean && _cleanable(item)) await _cleanCard([item], quiet: true);
    } on TransferCancelled {
      _originalQueued.remove(id);
      _changed();
    } catch (err) {
      _set(() {
        _originalQueued.remove(id); // let it be retried
        _status = '${e.name} 원본 받기 실패: $err';
      });
      _changed();
    } finally {
      _originalsActive--;
    }
  }

  Future<void> _save(Received r) async {
    if (r.saved || r.originalPath == null) return;
    try {
      if (!await Gal.hasAccess(toAlbum: true)) await Gal.requestAccess(toAlbum: true);
      // the gallery copy takes its file's name: give it the camera's (DSC00401.jpg), not the app's internal id
      final named = File('${Directory.systemTemp.path}/${r.name}.jpg');
      await File(r.originalPath!).copy(named.path);
      try {
        await Gal.putImage(named.path, album: 'Tether');
      } finally {
        named.delete().catchError((_) => named);
      }
      _set(() => r.saved = true);
      await _adoptGalleryCopy(r);
      _store.save(_photos);
    } catch (err) {
      _set(() => _status = '사진첩 저장 실패: $err');
    }
  }

  /// the app can open the gallery file and it is whole (some Android builds refuse direct paths into Pictures/)
  bool _readable(String path, int expectSize) {
    try {
      final f = File(path).openSync();
      try {
        final head = f.readSync(2);
        return head.length == 2 && head[0] == 0xff && head[1] == 0xd8 && (expectSize <= 0 || f.lengthSync() == expectSize);
      } finally {
        f.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  /// one original on the phone: once the gallery holds a copy of the same size, the app reads that one and drops its own
  Future<bool> _adoptGalleryCopy(Received r) async {
    final own = r.originalPath;
    if (own == null || !_store.owns(own)) return false;
    try {
      final path = await _gallery.invokeMethod<String>('savedPath', {'name': r.name});
      if (path == null) return false;
      final mine = File(own);
      if (!_readable(path, mine.lengthSync())) return false; // the app cannot read it back: keep its own copy
      r.originalPath = path;
      await mine.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------ controls
  Future<Map<String, dynamic>?> _exposureOp(String op) async {
    try {
      final x = await _client?.exposure(op);
      if (x == null) return null;
      if (x['error'] != null && x['aperture'] == null) {
        _set(() => _status = '설정 변경 실패: ${x['error']}');
        return null;
      } else {
        _set(() {
          _exposure = x;
          if (x['error'] != null) _status = '${x['error']}';
        });
      }
      return x;
    } catch (err) {
      _set(() => _status = '설정 변경 실패: $err');
      return null;
    }
  }

  /// one Fn setting on the camera (kind focus / area / metering / drive / wb / dro / effect / silent)
  Future<void> _setSetting(String kind, String value) async {
    try {
      final res = await _client?.command('/setting', {'kind': kind, 'value': value});
      if (res == null) return;
      if (res['type'] == 'settings') _settings.value = res;
      if (res['error'] != null) _set(() => _status = '${res['error']}');
    } catch (err) {
      _set(() => _status = '설정 변경 실패: $err');
    }
  }

  Widget _settingsPanel() => ValueListenableBuilder<Map<String, dynamic>?>(
        valueListenable: _settings,
        builder: (_, s, _) => CameraSettingsPanel(settings: _connected ? s : null, onSet: _setSetting),
      );

  Future<void> _command(String path, Map<String, String> q) async {
    try {
      final res = await _client?.command(path, q);
      if (res == null) return;
      if (res['error'] != null) {
        _set(() => _status = '실패: ${res['error']}');
      } else if (res['type'] == 'job') {
        _set(() => _job = res);
      }
    } catch (err) {
      _set(() => _status = '실패: $err');
    }
  }

  bool _shooting = false; // pressed, shot not stored yet
  final ValueNotifier<bool> _busyNote = ValueNotifier(false); // the same, for the full-screen pages
  late final FloatShutter _float = FloatShutter(
    shoot: () {
      if (_connected) _shutter();
    },
    busy: _busyNote,
  );

  void _setShooting(bool v) {
    _set(() => _shooting = v);
    _busyNote.value = v;
  }
  bool _flash = false;
  Timer? _shootTimeout;

  Future<void> _shutter() async {
    HapticFeedback.mediumImpact();
    _shootTimeout?.cancel();
    _busyNote.value = true;
    _set(() {
      _shooting = true;
      _flash = true;
    });
    Future<void>.delayed(const Duration(milliseconds: 90), () => _set(() => _flash = false));
    _shootTimeout = Timer(const Duration(seconds: 6), () => _setShooting(false));
    try {
      await _client?.shutter();
    } catch (err) {
      _setShooting(false);
      _set(() => _status = '셔터 실패: $err');
    }
  }

  Future<void> _manualConnect() async {
    final ctl = TextEditingController();
    final host = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('카메라 IP 직접 입력'),
        content: TextField(
          controller: ctl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: '예: 192.168.43.120'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('연결')),
        ],
      ),
    );
    if (host == null || host.isEmpty) return;
    final cam = await Discovery.probe(host);
    if (cam == null) {
      _set(() => _status = '$host 에서 카메라가 응답하지 않아요.');
      return;
    }
    (await SharedPreferences.getInstance()).setString('lastHost', host);
    _client?.close(); // the running loop reconnects using lastHost
  }

  /// the gallery comes up from below, as the strip is swiped up, and goes back down
  void _openGallery() {
    Navigator.of(context).push(_UpRoute<void>(
      builder: (_) => GalleryPage(
        photos: _visible,
        changes: _photosChanged,
        client: () => _client,
        cachedPreview: _cachedPreview,
        turnsFor: _cardShotTurns,
        rotate: _rotateCardShot,
        cleanableCount: () => _cleanables.length,
        cleanAll: () => _cleanCard(_cleanables),
        autoClean: () => _autoClean,
        setAutoClean: _setAutoClean,
        openReceived: _openViewer,
        importOne: _importOne,
        cardShots: () => _cardShots,
        deleteShots: _deleteFromCard,
        deleteReceived: _deleteReceived,
        refreshCard: _refreshCard,
        cardThumb: (e) => _cardThumb(e),
        picks: _picks,
        setPicks: _setPicks,
        fetchPicks: () => _fetchPicks(),
        transferBar: () => _transferBar(),
      ),
    ));
  }

  void _openViewer(int index, {bool fromMain = false}) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(
      builder: (_) => ReviewPage(
        photos: _visible,
        changes: _photosChanged,
        initial: index,
        onRate: (p, v) => _rate(p as Received, v),
        onFavorite: (p) => _favorite(p as Received),
        originalState: (p) => _originalState(p as Received),
        onFetchOriginal: (p) => _fetchLater(p as Received),
        onRotate: (p) => _rotate(p as Received),
        onEditTime: (p) => _editTakenTime(p as Received),
        shutter: fromMain ? _float : null, // the gallery's viewer has no shutter
      ),
    ))
        .then((_) => _syncSystemUi(force: true));
  }

  void _openLiveFull() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(
          builder: (_) => LiveFullPage(
            frame: _liveFrame,
            frameSize: () => _frameSize,
            assist: _assist,
            analysis: _liveAnalysis,
            focus: _focusAt,
            shutter: _float,
          ),
        ))
        .then((_) => _syncSystemUi(force: true));
  }

  // ------------------------------------------------------------ system bars: hidden on the side, shown upright
  bool? _uiLandscape;

  void _syncSystemUi({bool? landscape, bool force = false}) {
    final l = landscape ?? _uiLandscape ?? false;
    if (!force && l == _uiLandscape) return;
    _uiLandscape = l;
    SystemChrome.setEnabledSystemUIMode(l ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  /// "ILCE-6500" reads as "α6500"
  String get _modelName => _model.startsWith('ILCE-') ? 'α${_model.substring(5)}' : _model;

  // ------------------------------------------------------------ UI
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        if (appTheme.value.photoWash) Positioned.fill(child: _photoWash()),
        LayoutBuilder(builder: (context, box) {
          final landscape = box.maxWidth > box.maxHeight;
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncSystemUi(landscape: landscape));
          // upright: the status bar stays, so the top is kept clear; on the side the bars are hidden and the
          // picture runs under the camera's punch hole, only the panel keeps clear of it
          if (!landscape) return SafeArea(child: _portraitLayout());
          return _sideLayout(box.maxWidth, box.maxHeight);
        }),
        // a camera-like blink on the press
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _flash ? 0.45 : 0,
            duration: Duration(milliseconds: _flash ? 30 : 160),
            child: Container(color: Colors.white),
          ),
        ),
      ]),
    );
  }

  /// the controls in one band: the exposure values and dial on the left, live view and tools stacked, then the
  /// shutter. On a wide screen the dial keeps a sensible width and the buttons sit centred in the rest.
  Widget _controls({double shutter = 66}) => LayoutBuilder(builder: (context, box) {
        final card = CameraCard(
            state: _connected ? _exposure : null, onOp: _exposureOp, model: _model, compact: true, multiStep: !_older(_camApp, '0.7.3'));
        final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
          Column(mainAxisSize: MainAxisSize.min, children: [
            RoundButton(icon: Icons.videocam_outlined, tooltip: '라이브 뷰', active: _liveOn, onTap: _connected ? _toggleLive : null),
            const SizedBox(height: 10),
            RoundButton(icon: Icons.tune, tooltip: '보조 표시 · 촬영 모드', onTap: _openToolsSheet),
          ]),
          const SizedBox(width: 12),
          ShutterButton(onTap: _connected ? _shutter : null, busy: _shooting, size: shutter),
        ]);
        if (box.maxWidth < 560) {
          return Row(children: [Expanded(child: card), const SizedBox(width: 10), buttons, const SizedBox(width: 2)]);
        }
        return Row(children: [
          SizedBox(width: (box.maxWidth * 0.62).clamp(300.0, 460.0), child: card),
          Expanded(child: Center(child: buttons)),
        ]);
      });

  /// upright (cover or inner screen): status, the picture, the controls band, the strip (swipe it up: the gallery)
  Widget _portraitLayout() => Column(children: [
        _topBar(),
        Expanded(child: ColoredBox(color: Colors.black, child: _mainView())), // the picture's own area stays black
        Container(color: panelBg, padding: const EdgeInsets.fromLTRB(8, 8, 8, 6), child: _controls()),
        Container(color: panelBg, child: _stripArea(thumb: 96)),
      ]);

  /// on its side (cover or inner screen). The panel on the right is as wide as the picture leaves: the picture
  /// (3:2) gets the height and the width it can use, so there are no black bands around it. Where the thumbnails
  /// fit under everything without making the panel too wide, they run along the bottom across the whole screen;
  /// otherwise (a short screen) they go to the bottom of the panel and the picture takes the full height.
  /// The Tether 사진 / SD 카드 tabs are always at the bottom of the panel.
  Widget _sideLayout(double width, double height) {
    final tall = height >= 520;
    const bar = 40.0, aspect = 1.5, minPanel = 230.0, rowChrome = 14.0 + 12.0;
    // the picture sits against the top at 3:2 with its bar right under it; spare height below is the strip's colour
    final left = LayoutBuilder(builder: (context, box) {
      final photoH = (box.maxWidth / aspect).clamp(0.0, box.maxHeight - bar);
      return Column(children: [
        SizedBox(height: photoH, child: ColoredBox(color: Colors.black, child: _mainContent(bar: false))),
        Container(color: Colors.black, child: _barNow()),
        Expanded(child: Container(color: panelBg)),
      ]);
    });
    var thumb = tall ? 100.0 : 72.0;
    final panelBelow = width - (height - bar - thumb - rowChrome) * aspect;
    if (panelBelow <= 360) {
      var panel = panelBelow;
      if (panel < minPanel) {
        // the picture is held by the width: its spare height goes to the thumbnails
        panel = minPanel;
        final photoH = (width - panel) / aspect;
        thumb = (height - bar - photoH - rowChrome).clamp(thumb, 140.0);
      }
      return Column(children: [
        Expanded(child: Row(children: [Expanded(child: left), _sidePanel(width, panel, tall: tall, thumbs: null)])),
        Container(color: panelBg, child: _thumbRow(thumb)),
      ]);
    }
    final panel = (width - (height - bar) * aspect).clamp(minPanel, width * 0.5);
    return Row(children: [
      Expanded(child: left),
      _sidePanel(width, panel, tall: tall, thumbs: (height * 0.22).clamp(56.0, 100.0)),
    ]);
  }

  /// the right panel: status, exposure (two rows when narrow), the buttons, the tools on a tall screen, and at the
  /// bottom the tabs (and the thumbnails, when given their size). Kept clear of the camera hole.
  Widget _sidePanel(double screenW, double panel, {required bool tall, double? thumbs}) {
    // a camera hole at the top edge over the panel: the panel starts below it; anywhere else it is ignored
    var top = 0.0;
    for (final c in _cutouts) {
      if (c.right > screenW - panel && c.top < 60 && c.bottom > top) top = c.bottom;
    }
    final controls = <Widget>[
      _topBar(stacked: true),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
        child: CameraCard(
            state: _connected ? _exposure : null,
            onOp: _exposureOp,
            model: _model,
            compact: true,
            twoRows: panel < 330,
            multiStep: !_older(_camApp, '0.7.3')),
      ),
      Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: _sideButtons(shutter: tall ? 64 : 56)),
    ];
    return Container(
      width: panel,
      color: panelBg,
      padding: EdgeInsets.only(top: top),
      child: Column(children: [
        Expanded(
          child: tall
              ? Column(children: [
                  ...controls,
                  Expanded(
                    child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                      // shooting modes stay behind the tools button: here they crowded the panel
                      Section(title: '카메라 설정', child: _settingsPanel()),
                      Section(title: '라이브 뷰 보조', child: _assistToggles(wrap: true)),
                    ]),
                  ),
                ])
              : ListView(padding: EdgeInsets.zero, children: controls), // a short screen: never overflows
        ),
        SizedBox(height: 36, child: _stripTabs()),
        if (thumbs != null) _thumbRow(thumbs),
      ]),
    );
  }

  // ------------------------------------------------------------ camera holes in the screen (logical pixels)
  List<Rect> _cutouts = const [];

  Future<void> _readCutouts() async {
    try {
      final raw = await _gallery.invokeMethod<List<Object?>>('cutouts') ?? const [];
      final ratio = WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
      final rects = [
        for (final r in raw.cast<List<Object?>>())
          Rect.fromLTRB((r[0] as num) / ratio, (r[1] as num) / ratio, (r[2] as num) / ratio, (r[3] as num) / ratio)
      ];
      _set(() => _cutouts = rects);
    } catch (_) {}
  }

  @override
  void didChangeMetrics() {
    // rotated or folded: the hole moved; ask once the window has settled
    Future<void>.delayed(const Duration(milliseconds: 300), _readCutouts);
  }

  /// tools, live view, shutter in one row (under the dial, on the side layouts)
  Widget _sideButtons({double shutter = 60}) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        RoundButton(icon: Icons.tune, tooltip: '보조 표시 · 촬영 모드', onTap: _openToolsSheet),
        RoundButton(icon: Icons.videocam_outlined, tooltip: '라이브 뷰', active: _liveOn, onTap: _connected ? _toggleLive : null),
        ShutterButton(onTap: _connected ? _shutter : null, busy: _shooting, size: shutter),
      ]);

  /// status and the auto-save / originals / IP buttons in one row; [stacked] (the narrow side panel): the status on a
  /// row of its own, so the buttons never cover it
  Widget _topBar({bool stacked = false}) {
    final status = Row(children: [
      const SizedBox(width: 12),
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(shape: BoxShape.circle, color: _connected ? const Color(0xff4cd964) : const Color(0xffff453a)),
      ),
      const SizedBox(width: 8),
      Expanded(child: _statusLine()),
    ]);
    final buttons = <Widget>[
          // gallery auto-save, spelled out: an icon alone read the same on and off
      Padding(
        padding: const EdgeInsets.only(right: 4),
        child: GestureDetector(
          onTap: () async {
            _set(() {
              _autoSave = !_autoSave;
              _status = _autoSave ? '받은 원본을 사진첩에 자동으로 저장해요' : '사진첩 자동 저장을 껐어요';
            });
            (await SharedPreferences.getInstance()).setBool('autoSave', _autoSave);
          },
          child: _pill(
            on: _autoSave,
            flatColor: Colors.transparent,
            child: Text(_autoSave ? '자동 저장 켬' : '자동 저장 끔',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _autoSave ? accent : dim)),
          ),
        ),
      ),
      if (_connected && _previewOnly.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: GestureDetector(
            onTap: _fetchAllOriginals,
            child: _pill(
              on: false,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.download, size: 14, color: Colors.white),
                const SizedBox(width: 4),
                Text('원본 ${_previewOnly.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      IconButton(
        tooltip: 'IP 직접 입력',
        iconSize: 20,
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.settings_ethernet, color: dim),
        onPressed: _manualConnect,
      ),
    ];
    if (!stacked) return SizedBox(height: 44, child: Row(children: [Expanded(child: status), ...buttons]));
    return Column(children: [
      SizedBox(height: 34, child: status),
      SizedBox(height: 40, child: Row(children: [const SizedBox(width: 8), ...buttons])),
    ]);
  }

  /// the big picture: a shot picked from the strip, else live view when it is on, else the newest photo, with a bar
  /// of name, stars, heart and buttons below it. Nothing ever sits on the photo or changes its size: progress
  /// (preview sync, originals) goes in the top bar's status line.
  Widget _mainView() => _mainContent();

  /// the picture alone, and with [bar] its bar below it (upright screens; on the side the bar is in the panel)
  Widget _mainContent({bool bar = true}) {
    final card = _cardView ? _cardPick : null;
    if (card != null) {
      final img = _Zoomable(key: ValueKey(card.key), child: _cardImage(card));
      return bar ? Column(children: [Expanded(child: img), _cardBar(card)]) : img;
    }
    final picked = _selected != null && _visible.contains(_selected) ? _selected : null;
    if (picked == null && _liveOn && _frame != null) {
      return bar ? Column(children: [Expanded(child: _liveArea()), _liveBar()]) : _liveArea();
    }
    final shown = picked ?? (_visible.isEmpty ? null : _visible.first);
    if (shown == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.photo_camera_outlined, size: 40, color: dim),
          const SizedBox(height: 10),
          Text(_connected ? '셔터를 누르면 사진이 여기에 떠요' : '카메라에서 Tether Cam을 켜주세요', style: TextStyle(color: dim)),
        ]),
      );
    }
    final img = _Zoomable(
      key: ValueKey(shown.id),
      child: RotatedBox(quarterTurns: shown.displayTurns, child: Image(image: shown.image, fit: BoxFit.contain, gaplessPlayback: true)),
    );
    return bar ? Column(children: [Expanded(child: img), _photoBar(shown, picked != null)]) : img;
  }

  /// the bar that goes with what the picture shows (for the side panel); a fixed height either way
  Widget _barNow() {
    final card = _cardView ? _cardPick : null;
    if (card != null) return _cardBar(card);
    final picked = _selected != null && _visible.contains(_selected) ? _selected : null;
    if (picked == null && _liveOn && _frame != null) return _liveBar();
    final shown = picked ?? (_visible.isEmpty ? null : _visible.first);
    if (shown == null) return const SizedBox(height: 40);
    return _photoBar(shown, picked != null);
  }

  /// under live view: rate, a running job, the live-view aids (off the picture), full screen
  Widget _liveBar() => SizedBox(
        height: 40,
        child: Row(children: [
          const SizedBox(width: 10),
          _chip('LIVE  ${_fps.toStringAsFixed(0)}fps', const Color(0xffe0403a)),
          if (_job != null && _job!['kind'] != null) ...[const SizedBox(width: 6), _jobChip()],
          const SizedBox(width: 4),
          Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: _assistToggles())),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '라이브 뷰 전체 화면',
            icon: const Icon(Icons.open_in_full, size: 20),
            onPressed: _openLiveFull,
          ),
        ]),
      );

  Widget _photoBar(Received shown, bool picked) {
    final back = picked
        ? GestureDetector(
            onTap: () => _set(() => _selected = null),
            child: _chip(_liveOn ? '●  라이브 뷰로' : '최신 사진으로', _liveOn ? const Color(0xffe0403a) : const Color(0xff3a3a3c)),
          )
        : null;
    final name = Text(
      shown.original ? shown.name : '${shown.name}  ·  원본 ${(shown.progress * 100).round()}%',
      style: const TextStyle(fontSize: 12, color: Color(0xffd0d0d0)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final actions = <Widget>[
      if (!shown.original && shown.sourceJpg != null && !_originalQueued.contains(shown.id))
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '원본 받기',
          icon: const Icon(Icons.download, size: 22),
          onPressed: _connected ? () => _fetchLater(shown) : null,
        ),
      if (shown.original && !shown.saved)
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '사진첩에 다시 저장',
          icon: Icon(Icons.save_alt, size: 21, color: accent),
          onPressed: () async {
            await _save(shown);
            _changed();
          },
        ),
      StarRating(rating: shown.rating, onChanged: (v) => _rate(shown, v), size: 20),
      IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: '사진첩 즐겨찾기',
        icon: Icon(shown.favorite ? Icons.favorite : Icons.favorite_border,
            size: 22, color: shown.favorite ? const Color(0xffff4d6d) : Colors.white70),
        onPressed: () => _favorite(shown),
      ),
      IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: '크게 보기',
        icon: const Icon(Icons.open_in_full, size: 20),
        onPressed: () => _openViewer(_visible.indexOf(shown), fromMain: true),
      ),
    ];
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 340) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 2, 0),
          child: SizedBox(
            height: 40,
            child: Row(children: [if (back != null) ...[back, const SizedBox(width: 8)], Expanded(child: name), ...actions]),
          ),
        );
      }
      // cover screen: two rows
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 0),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [if (back != null) ...[back, const SizedBox(width: 8)], Expanded(child: name)]),
          SizedBox(height: 40, child: Row(mainAxisAlignment: MainAxisAlignment.end, children: actions)), // fixed: the photo above keeps its size
        ]),
      );
    });
  }

  static const _gallery = MethodChannel('tether/gallery');

  /// toggle the gallery favourite of the saved original; the status line says how Android took it (test build)
  Future<void> _favorite(Received r) async {
    if (!r.saved) {
      _set(() => _status = '원본이 사진첩에 저장된 뒤에 즐겨찾기할 수 있어요');
      return;
    }
    final on = !r.favorite;
    try {
      final how = await _gallery.invokeMethod<String>('favorite', {'name': r.name, 'on': on});
      if (how == 'denied') {
        _set(() => _status = '즐겨찾기를 취소했어요');
        return;
      }
      _set(() {
        r.favorite = on;
        _status = '${on ? '즐겨찾기 추가' : '즐겨찾기 해제'} (${how == 'direct' ? '바로 적용' : '확인 후 적용'})';
      });
      _store.save(_photos);
      _photosChanged.value++;
    } on PlatformException catch (e) {
      _set(() => _status = '즐겨찾기 실패: ${e.message}');
    }
  }

  // ------------------------------------------------------------ shooting time fix (a camera clock that was wrong)
  /// pick the right date and time for [r]; then offer the same shift to the other shots of that wrong year
  Future<void> _editTakenTime(Received r) async {
    try {
      await _editTakenTimeNow(r);
    } catch (err) {
      _toast('촬영 시각을 못 바꿨어요: $err');
    }
  }

  /// a short message over whatever page is open (the status line is hidden behind the photo viewer)
  void _toast(String msg) {
    _set(() => _status = msg);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _editTakenTimeNow(Received r) async {
    final path = r.originalPath;
    if (path == null) return;
    // read right here (64 KB of header): Isolate.run from this State failed silently, its closure was not sendable
    int? oldMs;
    try {
      oldMs = exifTakenAt(path);
    } catch (err) {
      _toast('${r.name} 촬영 시각을 못 읽었어요: $err');
      return;
    }
    final old = oldMs == null ? null : DateTime.fromMillisecondsSinceEpoch(oldMs, isUtc: true);
    final start = old ?? DateTime.now();
    if (!mounted) return;
    final day = await showDatePicker(
      context: context,
      initialDate: start.isAfter(DateTime.now()) ? DateTime.now() : start,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      helpText: '${r.name} 촬영 날짜',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay(hour: start.hour, minute: start.minute), helpText: '촬영 시각');
    if (time == null || !mounted) return;
    final wall = DateTime.utc(day.year, day.month, day.day, time.hour, time.minute, start.second);
    if (!await _setTakenTime(r, wall)) {
      _toast('${r.name} 촬영 시각을 못 바꿨어요 (사진첩 파일에 쓸 수 없어요)');
      return;
    }
    _toast('${r.name} 촬영 시각을 ${exifTimeText(wall)}(으)로 바꿨어요');
    // the same wrong clock moved the others of that year by the same amount
    if (old != null && old.year != wall.year) {
      final delta = wall.difference(old);
      final others = [
        for (final p in _photos)
          if (!identical(p, r) && p.original && p.exifTime && DateTime.fromMillisecondsSinceEpoch(p.takenAt, isUtc: true).year == old.year) p
      ];
      if (others.isNotEmpty && mounted) {
        final days = delta.inDays, hours = delta.inHours - delta.inDays * 24, mins = delta.inMinutes % 60;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('${old.year}년 사진 ${others.length}장 더 있어요'),
            content: Text('카메라 시계가 틀렸던 같은 사진들이면, 똑같이 '
                '${days != 0 ? '$days일 ' : ''}${hours != 0 ? '$hours시간 ' : ''}${mins != 0 ? '$mins분 ' : ''}옮길까요?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('이 사진만')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text('${others.length}장 모두')),
            ],
          ),
        );
        if (ok == true) {
          var n = 0;
          for (final p in others) {
            final w = DateTime.fromMillisecondsSinceEpoch(p.takenAt, isUtc: true).add(delta);
            if (await _setTakenTime(p, w)) n++;
          }
          _toast('촬영 시각을 ${n + 1}장 고쳤어요');
        }
      }
    }
    _photos.sort((a, b) => b.sortTime.compareTo(a.sortTime));
    _store.save(_photos);
    _changed();
  }

  /// rewrite the original's EXIF times (and the gallery's date) to [wall], a wall-clock time held as UTC
  Future<bool> _setTakenTime(Received r, DateTime wall) async {
    final path = r.originalPath;
    if (path == null) return false;
    final List<int> offsets;
    try {
      offsets = exifTimeOffsets(path);
    } catch (_) {
      return false;
    }
    if (offsets.isEmpty) return false;
    final bytes = Uint8List.fromList(exifTimeText(wall).codeUnits);
    try {
      if (_store.owns(path)) {
        final f = await File(path).open(mode: FileMode.append); // append mode: writes at the set position, keeps the rest
        try {
          for (final o in offsets) {
            await f.setPosition(o);
            await f.writeFrom(bytes);
          }
        } finally {
          await f.close();
        }
      } else {
        // the gallery copy: written through the media store, which also takes the new date for the gallery's order
        final local = DateTime(wall.year, wall.month, wall.day, wall.hour, wall.minute, wall.second);
        final ok = await _gallery.invokeMethod<bool>('patchSaved',
            {'name': r.name, 'offsets': offsets, 'bytes': bytes, 'takenMs': local.millisecondsSinceEpoch});
        if (ok != true) return false;
      }
    } catch (_) {
      return false;
    }
    r.takenAt = wall.millisecondsSinceEpoch;
    r.exifTime = true;
    return true;
  }

  void _rotate(Received r) {
    _set(() => r.userTurns = (r.userTurns + 1) % 4);
    _store.save(_photos);
    _changed();
  }

  void _rate(Received r, int stars) {
    _set(() => r.rating = stars);
    _store.save(_photos);
    _photosChanged.value++;
  }

  Widget _liveArea() {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      final rect = containRect(_frameSize, size);
      return Stack(fit: StackFit.expand, children: [
        GestureDetector(
          onTapUp: (d) => _tapFocus(d.localPosition, size),
          child: Image.memory(_frame!, gaplessPlayback: true, fit: BoxFit.contain),
        ),
        IgnorePointer(child: CustomPaint(painter: AssistPainter(rect, _assist, _analysis))),
        if (_focusMark != null)
          Positioned(
            left: rect.left + rect.width * _focusMark!.dx - 28,
            top: rect.top + rect.height * _focusMark!.dy - 28,
            child: IgnorePointer(
              child: Container(width: 56, height: 56, decoration: BoxDecoration(border: Border.all(color: const Color(0xff4cd964), width: 2))),
            ),
          ),
      ]);
    });
  }

  Widget _assistToggles({bool wrap = false, VoidCallback? after}) {
    Widget t(String key, String label, bool on) => Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: GestureDetector(
            onTap: () async {
              await _toggleAssist(key);
              after?.call();
            },
            child: _pill(
              on: on,
              flatBorder: Colors.transparent,
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: on ? accent : Colors.white)),
            ),
          ),
        );
    final items = [
      t('grid', '격자', _assist.grid),
      t('histogram', '히스토그램', _assist.histogram),
      t('peaking', '피킹', _assist.peaking),
      t('zebra', '제브라', _assist.zebra),
      t('waveform', '파형', _assist.waveform),
      t('vectorscope', '벡터스코프', _assist.vectorscope),
      t('false', '폴스 컬러', _assist.colors == 'false'),
      t('el', 'EL 존', _assist.colors == 'el'),
      t('mask', _assist.mask.isEmpty ? '마스크' : '마스크 ${_assist.mask}', _assist.mask.isNotEmpty),
    ];
    return wrap ? Wrap(children: items) : Row(mainAxisSize: MainAxisSize.min, children: items);
  }

  Widget _jobChip() {
    final j = _job!;
    final kind = j['kind'] as String;
    final done = (j['done'] as num?)?.toInt() ?? 0, total = (j['total'] as num?)?.toInt() ?? 0;
    final label = switch (kind) {
      'timer' => '셀프타이머 ${total - done}초',
      'interval' => '인터벌 $done / $total',
      'bracket' => '브라케팅 $done / $total',
      _ => kind,
    };
    return GestureDetector(onTap: () => _command('/stop', const {}), child: _chip('$label  ·  눌러서 중지', const Color(0xff5e5ce6)));
  }

  Widget _chip(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(4)),
        child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
      );

  /// folded: live view helpers and shooting modes in one sheet
  void _openToolsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: appTheme.value.glass ? const Color(0x9c24242a) : panelBg,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => _sheetGlass(SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Section(title: '카메라 설정', child: _settingsPanel()),
              Section(title: '테마', initiallyOpen: false, child: _themePicker()),
              Section(
                title: '라이브 뷰 보조',
                child: _assistToggles(wrap: true, after: () => setSheet(() {})),
              ),
              Section(
                title: '촬영 모드',
                child: _connected
                    ? ShootSheet(command: _command, evStep: (_exposure?['evStep'] as num?)?.toDouble() ?? 1 / 3, inline: true)
                    : Text('카메라와 연결되면 쓸 수 있어요', style: TextStyle(color: dim)),
              ),
            ]),
          ),
        )),
      ),
    );
  }

  /// a sheet's content: in a glass theme, the screen behind it blurred
  Widget _sheetGlass(Widget child) => appTheme.value.glass
      // clipped to the sheet: unclipped, the blur covered the whole screen
      ? ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30), child: child),
        )
      : child;

  /// a glass theme's background: the shown photo (or the newest), blurred far past recognition and darkened, so the
  /// glass panels pick up its colours. Behind the panels only: the picture's own area stays black.
  Widget _photoWash() {
    final picked = _selected != null && _visible.contains(_selected) ? _selected : null;
    final shown = picked ?? (_visible.isEmpty ? null : _visible.first);
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [
          if (shown != null)
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 48, sigmaY: 48, tileMode: TileMode.clamp),
              child: Image(image: shown.image, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          const ColoredBox(color: Color(0xa0000000)),
        ]),
      ),
    );
  }

  /// the looks to choose from (AppTheme.all); the choice is kept
  Widget _themePicker() => ValueListenableBuilder<AppTheme>(
      valueListenable: appTheme,
      builder: (_, _, _) => Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in AppTheme.all)
          GestureDetector(
            onTap: () async {
              appTheme.value = t;
              (await SharedPreferences.getInstance()).setString('theme', t.id);
            },
            child: _pill(
              on: appTheme.value.id == t.id,
              child: Text(t.name,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: appTheme.value.id == t.id ? accent : Colors.white)),
            ),
          ),
      ]));

  void _themeChanged() => _set(() {}); // the whole screen in the new look

  // ------------------------------------------------------------ received / whole card
  /// the strip's height besides the thumbnails: handle, tabs, padding
  static const double _stripChrome = 14 + 32 + 16;

  /// upright: the handle, the two tabs and one row of thumbnails [thumb] high. Swipe it up: the gallery (the
  /// gallery button is gone); the thumbnails still scroll sideways.
  Widget _stripArea({double thumb = 96}) => _swipeUp(SizedBox(
        height: thumb + _stripChrome,
        child: Column(children: [
          _handle(),
          SizedBox(height: 32, child: _stripTabs()),
          Expanded(child: _cardView ? _cardStrip(thumb) : _strip(thumb)),
        ]),
      ));

  /// the handle and the thumbnails alone (the side layouts, whose tabs sit in the panel)
  Widget _thumbRow(double thumb) => _swipeUp(SizedBox(
        height: thumb + 14 + 12,
        child: Column(children: [
          _handle(),
          Expanded(child: _cardView ? _cardStrip(thumb, vertical: 0) : _strip(thumb, vertical: 0)),
        ]),
      ));

  Widget _handle() => SizedBox(
        height: 14,
        child: Center(
          child: Container(width: 40, height: 4, decoration: BoxDecoration(color: const Color(0xff5a5a5e), borderRadius: BorderRadius.circular(2))),
        ),
      );

  Widget _swipeUp(Widget child) {
    var pulled = 0.0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) => pulled = 0,
      onVerticalDragUpdate: (d) => pulled += d.delta.dy,
      onVerticalDragEnd: (d) {
        if (pulled < -40 || (d.primaryVelocity ?? 0) < -500) _openGallery();
      },
      child: child,
    );
  }

  // a narrow panel: the two tabs shrink a little rather than run off its edge
  Widget _stripTabs() => _swipeUp(Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Row(children: [
        const SizedBox(width: 10),
        _segment('Tether 사진 ${_visible.length}', !_cardView, () => _set(() {
              _cardView = false;
              _cardPick = null;
            })),
        const SizedBox(width: 6),
        _segment(_cardShots.isEmpty ? 'SD 카드' : 'SD 카드 ${_cardShots.length}', _cardView, _openCardView),
        if (_cardLoading) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))),
        const SizedBox(width: 8),
      ]))));

  /// a small "SD" mark: this shot is still on the card too (auto clean-up off, or a RAW+JPEG shot)
  Widget _sdMark() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
        child: const Text('SD', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
      );

  /// on the card as well as here
  bool _alsoOnCard(Received p) => p.original && p.source != null && p.sourceJpg != null && !p.cleanedFromCard;

  /// a pill (top bar buttons, aids, tabs): the basic theme's flat outline, or glass
  Widget _pill({
    required bool on,
    required Widget child,
    Color? flatColor,
    Color flatBorder = const Color(0xff5a5a5e),
    double radius = 14,
    EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
  }) {
    if (appTheme.value.glass) return surface(radius: 999, selected: on, padding: padding, child: child);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: on ? accent.withValues(alpha: 0.18) : (flatColor ?? cardBg),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: on ? accent : flatBorder),
      ),
      child: child,
    );
  }

  Widget _segment(String label, bool on, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: _pill(
          on: on,
          flatColor: Colors.transparent,
          flatBorder: const Color(0xff4a4a4e),
          radius: 12,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: on ? accent : dim)),
        ),
      );

  Future<void> _openCardView() async {
    _set(() => _cardView = true);
    if (_client == null) {
      if (_cardShots.isEmpty) _set(() => _status = '카메라와 한 번 연결되면 SD 카드 목록이 폰에 남아요');
      return;
    }
    _set(() => _cardLoading = true);
    try {
      await _refreshCard();
    } catch (err) {
      _set(() => _status = 'SD 카드 목록을 못 읽었어요: $err');
    }
    _set(() => _cardLoading = false);
  }

  void _setCardShots(List<PhotoEvent> all) {
    // deleted in the app or cleaned up: gone from the list now (the camera deletes them a few seconds later)
    final shots = [for (final e in all) if (!_cardDeletes.containsKey(e.key) && !_cardGone.contains(e.key)) e];
    _set(() => _cardShots = shots);
    _store.saveCardList(shots);
    _changed(); // the gallery's "SD 카드" follows
  }

  /// the card's listing, fresh from the camera when connected (the kept one otherwise)
  Future<List<PhotoEvent>> _refreshCard() async {
    final c = _client;
    if (c == null) return _cardShots;
    final shots = await c.list(limit: 2000);
    _setCardShots(shots);
    _syncPreviews(c, shots);
    return shots;
  }

  // ------------------------------------------------------------ SD card deletes from the app (sent now, or on connecting)
  final Map<String, int> _cardDeletes = {}; // card path -> size the camera checks before deleting
  final Set<String> _cardGone = {}; // accepted by the camera for deletion: kept off the list until the card agrees

  void _saveCardDeletes() => SharedPreferences.getInstance()
      .then((p) => p.setStringList('cardDeletes', [for (final e in _cardDeletes.entries) '${e.value}|${e.key}']));

  /// delete these shots from the SD card: off the list at once; the camera deletes them now if connected, else on connecting
  Future<void> _deleteFromCard(List<PhotoEvent> shots) async {
    for (final e in shots) {
      _cardDeletes[e.key] = e.jpg != null ? e.jpgSize : e.rawSize;
    }
    _saveCardDeletes();
    _setCardShots(_cardShots);
    final keys = {for (final e in shots) e.key};
    for (final r in List<Received>.of(_photos)) {
      if (!keys.contains(r.source)) continue;
      if (r.original) {
        r.cleanedFromCard = true; // the phone's copy stays
      } else {
        await _store.remove(_photos, r); // a preview of a shot that is gone
      }
    }
    _store.save(_photos);
    _changed();
    if (_client != null) {
      await _sendCardDeletes();
    } else {
      _set(() => _status = 'SD 카드에서 ${shots.length}장 삭제 예약 · 카메라가 연결되면 지워요');
    }
  }

  Future<void> _sendCardDeletes() async {
    final c = _client;
    if (c == null || _cardDeletes.isEmpty) return;
    var done = 0, refused = 0;
    for (final e in Map.of(_cardDeletes).entries) {
      final Map<String, dynamic> res;
      try {
        res = await c.deleteFromCard(e.key, e.value, user: true);
      } catch (_) {
        break; // the link dropped: the rest go next time
      }
      _cardDeletes.remove(e.key);
      if (res['deleted'] == true || res['skipped'] == 'missing') {
        _cardGone.add(e.key);
        done++;
      } else {
        refused++; // changed on the card, protected, or an old camera app: it shows up again in the list
      }
    }
    _saveCardDeletes();
    if (done + refused > 0) {
      // the camera takes the request now and deletes a few seconds later, once it is idle (or when its app closes)
      _set(() => _status = 'SD 카드 삭제 $done장 요청 · 카메라가 몇 초 뒤 지워요${refused > 0 ? ' · $refused장은 못 지워요 (보호·변경됨)' : ''}');
    }
  }

  /// delete "Tether 사진" entries from the phone: the gallery copy, the app's files and the entry; with [alsoCard],
  /// those still on the SD card go from it too
  Future<void> _deleteReceived(List<Received> rs, bool alsoCard) async {
    var phone = 0;
    final card = <PhotoEvent>[];
    for (final r in rs) {
      final path = r.originalPath;
      if (path != null && !_store.owns(path)) {
        final n = await _gallery.invokeMethod<int>('deleteSaved', {'name': r.name}).catchError((_) => 0);
        if ((n ?? 0) == 0) continue; // the gallery would not let go: keep the entry rather than lose track
      }
      if (alsoCard && r.sourceJpg != null && !r.cleanedFromCard) {
        card.add(PhotoEvent(r.name, jpg: r.sourceJpg, jpgSize: r.cardSize, preview: r.sourceJpg));
      }
      _originalQueued.remove(r.id);
      await _store.remove(_photos, r); // the app's own files (preview, original if it kept one) and the entry
      phone++;
    }
    if (_selected != null && !_photos.contains(_selected)) _selected = null;
    _store.save(_photos);
    _changed();
    _toast('폰에서 $phone장 지웠어요${phone < rs.length ? ' · ${rs.length - phone}장은 사진첩이 거부했어요' : ''}');
    if (card.isNotEmpty) await _deleteFromCard(card);
  }

  // ------------------------------------------------------------ picks: card shots chosen (camera away or not) for their originals
  final Set<String> _picks = {};
  DateTime? _picksLater; // "나중에" was answered: not asked again on every Wi-Fi hiccup

  void _setPicks(Iterable<String> keys, bool on) {
    final k = keys.toList();
    _set(() => on ? _picks.addAll(k) : _picks.removeAll(k));
    SharedPreferences.getInstance().then((p) => p.setStringList('picks', _picks.toList()));
    _changed();
  }

  /// picks on the card whose original is not here yet
  List<PhotoEvent> get _pickedOnCard => [for (final e in _cardShots) if (_picks.contains(e.key) && e.jpg != null && !_isImported(e)) e];

  Future<void> _fetchPicks([List<PhotoEvent>? only]) async {
    final todo = only ?? _pickedOnCard;
    final gen = _cancelGen;
    for (final e in todo.reversed) {
      if (gen != _cancelGen) return; // called off: the picks stay
      await _importOne(e, originals: true); // a drop midway is caught up by the "wanted" refetch on reconnect
    }
    _setPicks([for (final e in todo) e.key], false);
    if (todo.isNotEmpty) _set(() => _status = '예약한 ${todo.length}장 원본을 받고 있어요');
  }

  /// on connecting: offer the originals picked while the camera was away
  Future<void> _offerPicks() async {
    if (_picks.isEmpty) return;
    final onCard = {for (final e in _cardShots) e.key};
    final done = [for (final k in _picks) if (!onCard.contains(k) || _cardShots.any((e) => e.key == k && _isImported(e))) k];
    if (done.isNotEmpty) _setPicks(done, false);
    final todo = _pickedOnCard;
    if (todo.isEmpty || !mounted) return;
    if (_picksLater != null && DateTime.now().difference(_picksLater!) < const Duration(minutes: 10)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('예약한 사진 ${todo.length}장'),
        content: const Text('카메라가 연결됐어요. 지금 원본을 받을까요?\n\n'
            '나중에 받아도 예약은 남아 있어요. 갤러리 → SD 카드에서 언제든 받을 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('나중에')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('지금 받기')),
        ],
      ),
    );
    if (ok == true && _client != null) {
      await _fetchPicks(todo);
    } else {
      _picksLater = DateTime.now();
    }
  }

  /// a card shot's thumbnail: the phone's preview when it has one (quick, and there with the camera away), else the camera's
  Widget _cardThumb(PhotoEvent e, {double? size, int cache = 240}) {
    Widget none() => Container(
        width: size, height: size, color: cardBg, child: Center(child: Text(e.name, style: TextStyle(fontSize: 9, color: dim))));
    final r = _cachedPreview(e);
    if (r != null) {
      return RotatedBox(quarterTurns: r.thumbTurns, child: Image(image: r.thumb, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true));
    }
    final c = _client;
    if (c == null || e.preview == null) return none();
    return RotatedBox(
      quarterTurns: _cardShotTurns(e),
      child: Image.network('${c.cam.base}/thumb?path=${Uri.encodeQueryComponent(e.preview!)}',
          width: size, height: size, fit: BoxFit.cover, cacheHeight: cache, gaplessPlayback: true, errorBuilder: (_, _, _) => none()),
    );
  }

  /// in "Tether 사진": its original is here or on its way (a preview alone does not count)
  bool _isImported(PhotoEvent e) => _visible.any((p) => p.source == e.key || (p.source == null && p.name == e.name));

  /// extra quarter turns the user gave a card shot that has nothing on the phone yet (this session only)
  final Map<String, int> _cardTurns = {};

  /// quarter turns that stand a card shot upright as shown: the phone's copy if any, else the camera's preview
  int _cardShotTurns(PhotoEvent e) {
    final r = _byKey(e.key);
    if (r != null && r.previewPath != null) return r.original ? r.userTurns % 4 : (exifTurns(e.rot) + r.userTurns) % 4;
    return (exifTurns(e.rot) + (_cardTurns[e.key] ?? 0)) % 4;
  }

  void _rotateCardShot(PhotoEvent e) {
    final r = _byKey(e.key);
    if (r != null) {
      _rotate(r);
    } else {
      _set(() => _cardTurns[e.key] = ((_cardTurns[e.key] ?? 0) + 1) % 4);
    }
  }

  /// its preview is on the phone (fetched in the background)
  Received? _cachedPreview(PhotoEvent e) {
    final r = _byKey(e.key);
    return r?.previewPath != null ? r : null;
  }

  Widget _cardStrip(double thumb, {double vertical = 6}) {
    if (_cardShots.isEmpty) {
      return Center(child: Text(_client == null ? '카메라와 한 번 연결되면 목록이 남아요' : '', style: TextStyle(color: dim)));
    }
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: vertical),
      itemCount: _cardShots.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (_, i) {
        final e = _cardShots[i];
        final sel = identical(e, _cardPick);
        return GestureDetector(
          onTap: () => _set(() => _cardPick = e),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: sel ? accent : Colors.transparent, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(children: [
                _cardThumb(e, size: thumb, cache: (thumb * 2).round()),
                if (_picks.contains(e.key) && !_isImported(e))
                  Positioned(right: 2, top: 2, child: Icon(Icons.bookmark, size: 15, color: accent)),
                if (_byKey(e.key)?.original ?? false)
                  const Positioned(right: 3, bottom: 3, child: Icon(Icons.check_circle, size: 14, color: Color(0xff4cd964)))
                else if (_isImported(e))
                  const Positioned(right: 3, bottom: 3, child: Icon(Icons.downloading, size: 14, color: Colors.white))
                else if (_cachedPreview(e) != null)
                  const Positioned(right: 3, bottom: 3, child: Icon(Icons.visibility, size: 13, color: Colors.white70)),
                if (e.jpg == null) Positioned(left: 3, top: 3, child: _chip('RAW', Colors.black54)),
              ]),
            ),
          ),
        );
      },
    );
  }

  /// a shot on the card, picked in "SD 카드": its 1616 px preview, straight from the camera
  Widget _cardImage(PhotoEvent e) {
    final cached = _cachedPreview(e);
    if (cached != null) return RotatedBox(quarterTurns: _cardShotTurns(e), child: Image(image: cached.image, fit: BoxFit.contain, gaplessPlayback: true));
    final c = _client;
    if (c == null) return const SizedBox();
    return RotatedBox(
      quarterTurns: _cardShotTurns(e),
      child: Image.network('${c.cam.base}/preview?path=${Uri.encodeQueryComponent(e.preview ?? '')}', fit: BoxFit.contain, gaplessPlayback: true,
          errorBuilder: (_, _, _) => Center(child: Text('미리보기를 못 받았어요', style: TextStyle(color: dim)))),
    );
  }

  Widget _cardBar(PhotoEvent e) {
    final c = _client;
    final imported = _isImported(e);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 6, 2),
      child: Row(children: [
        Expanded(
          child: Text('${e.name}  ·  ${imported ? 'Tether 사진에 있어요' : 'SD 카드에만 있어요'}',
              style: const TextStyle(fontSize: 12, color: Color(0xffd0d0d0)), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '오른쪽으로 돌리기',
          icon: const Icon(Icons.rotate_right, size: 22),
          onPressed: () => _rotateCardShot(e),
        ),
        if (!imported && c != null) FilledButton.tonal(onPressed: () => _importOne(e, originals: true), child: const Text('원본 받기')),
        if (!imported && c == null && e.jpg != null)
          FilledButton.tonal(
            onPressed: () => _setPicks([e.key], !_picks.contains(e.key)),
            child: Text(_picks.contains(e.key) ? '예약 취소' : '받기 예약'),
          ),
      ]),
    );
  }

  Future<void> _importOne(PhotoEvent e, {required bool originals}) async {
    await _onPhoto(e, original: originals, live: false);
    _set(() => _status = '${e.name} 원본을 받고 있어요');
  }

  Widget _strip(double thumb, {double vertical = 8}) {
    if (_visible.isEmpty) return const SizedBox();
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: vertical),
      itemCount: _visible.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (_, i) {
        final p = _visible[i];
        final isSel = identical(p, _selected) || (_selected == null && i == 0 && !(_liveOn && _frame != null));
        return GestureDetector(
          onTap: () => _set(() => _selected = (i == 0 && !_liveOn) ? null : p),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: isSel ? accent : Colors.transparent, width: 2),
            ),
            child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(children: [
              RotatedBox(quarterTurns: p.thumbTurns, child: Image(image: p.thumb, height: thumb, width: thumb, fit: BoxFit.cover, gaplessPlayback: true)),
              if (!p.original)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(value: p.progress, minHeight: 3, color: accent, backgroundColor: Colors.black45),
                ),
              if (p.saved) const Positioned(right: 3, bottom: 3, child: Icon(Icons.check_circle, size: 14, color: Color(0xff4cd964))),
              if (p.favorite) const Positioned(right: 3, top: 3, child: Icon(Icons.favorite, size: 13, color: Color(0xffff4d6d))),
              if (_alsoOnCard(p)) Positioned(left: 3, bottom: 3, child: _sdMark()),
              if (p.rating > 0)
                Positioned(
                  left: 3,
                  top: 3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                    child: Text('★' * p.rating, style: const TextStyle(fontSize: 9, color: Color(0xffffcc00))),
                  ),
                ),
            ]),
          ),
          ),
        );
      },
    );
  }
}

/// pinch to zoom the photo in the main view, double-tap back to the whole frame; starts fresh for every photo (keyed)
class _Zoomable extends StatefulWidget {
  final Widget child;
  const _Zoomable({super.key, required this.child});

  @override
  State<_Zoomable> createState() => _ZoomableState();
}

class _ZoomableState extends State<_Zoomable> {
  final _z = TransformationController();

  @override
  void dispose() {
    _z.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onDoubleTap: () => _z.value = Matrix4.identity(),
        child: InteractiveViewer(transformationController: _z, maxScale: 8, child: SizedBox.expand(child: widget.child)),
      );
}

/// a page that slides up from the bottom (and back down on close), for what is opened by swiping up
class _UpRoute<T> extends PageRouteBuilder<T> {
  _UpRoute({required WidgetBuilder builder})
      : super(
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (context, _, _) => builder(context),
          transitionsBuilder: (_, animation, _, child) => SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
            child: child,
          ),
        );
}
