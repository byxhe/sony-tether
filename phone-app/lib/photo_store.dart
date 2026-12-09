import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'camera_client.dart';
import 'mpf.dart';
import 'review_page.dart';

/// A received shot, kept as files in the app's storage: the ~1616 px preview first, the original once it arrives.
class Received implements ReviewPhoto {
  @override
  final String name;
  final String id; // unique across cards and folders: arrival time + camera file name
  bool hasRaw; // a RAW sits beside the JPG on the card (learned from the camera when it refuses a clean-up)
  final int previewMs;
  int? originalMs;
  String? previewPath;
  String? originalPath;
  bool saved;
  String? source; // where it is on the camera's card ("DCIM/103MSDCF/DSC00401.JPG"): skips it on import
  String? sourceJpg; // the card path of its JPG, to fetch the original later
  @override
  int rating; // 0..5 stars, set on the phone
  @override
  bool favorite; // Android's gallery favourite (MediaStore IS_FAVORITE)
  int orientation; // EXIF orientation of the original (1 upright, 6 / 8 turned)
  int userTurns; // extra quarter turns the user asked for
  int cardSize; // bytes of the JPG on the card, as received (the camera checks it before deleting)
  bool cleanedFromCard; // deleted from the camera's card after the original was safe here
  bool exifTime; // takenAt is the original's EXIF shooting time (the camera app's own clock cannot be trusted)
  bool wanted; // shot through Tether (or asked for): its original belongs here, fetched again after a drop
  int takenAt; // camera time of the shot (ms); 0 for shots received before it was recorded
  double progress = 0;

  Received({
    required this.name,
    required this.id,
    required this.hasRaw,
    required this.previewMs,
    this.originalMs,
    this.previewPath,
    this.originalPath,
    this.saved = false,
    this.rating = 0,
    this.favorite = false,
    this.source,
    this.sourceJpg,
    this.takenAt = 0,
    this.cardSize = 0,
    this.cleanedFromCard = false,
    this.wanted = false,
    this.exifTime = false,
    this.orientation = 1,
    this.userTurns = 0,
  });

  /// the preview has no orientation tag, the original does (and Flutter applies it): turn only what needs it
  @override
  int get displayTurns => ((original ? 0 : exifTurns(orientation)) + userTurns) % 4;

  /// thumbnails are cut from the preview when there is one
  int get thumbTurns => ((previewPath != null ? exifTurns(orientation) : 0) + userTurns) % 4;

  /// newest first by when it was shot; older entries fall back to when they arrived (the id's prefix)
  int get sortTime => takenAt > 0 ? takenAt : (int.tryParse(id.split('_').first) ?? 0);

  @override
  bool get original => originalPath != null;

  String get _best => originalPath ?? previewPath!;

  @override
  ImageProvider get image => FileImage(File(_best));

  ImageProvider get thumb => ResizeImage(FileImage(File(previewPath ?? originalPath!)), height: 200, policy: ResizeImagePolicy.fit);

  @override
  Future<Uint8List> bytes() => File(_best).readAsBytes();

  Map<String, dynamic> toJson() => {
        'name': name,
        'id': id,
        'hasRaw': hasRaw,
        'previewMs': previewMs,
        'originalMs': originalMs,
        'previewPath': previewPath,
        'originalPath': originalPath,
        'saved': saved,
        'rating': rating,
        'favorite': favorite,
        'source': source,
        'sourceJpg': sourceJpg,
        'takenAt': takenAt,
        'cardSize': cardSize,
        'cleanedFromCard': cleanedFromCard,
        'wanted': wanted,
        'exifTime': exifTime,
        'orientation': orientation,
        'userTurns': userTurns,
      };

  static Received fromJson(Map<String, dynamic> j) => Received(
        name: j['name'] as String,
        id: j['id'] as String,
        hasRaw: j['hasRaw'] as bool? ?? false,
        previewMs: (j['previewMs'] as num?)?.toInt() ?? 0,
        originalMs: (j['originalMs'] as num?)?.toInt(),
        previewPath: j['previewPath'] as String?,
        originalPath: j['originalPath'] as String?,
        saved: j['saved'] as bool? ?? false,
        rating: (j['rating'] as num?)?.toInt() ?? 0,
        favorite: j['favorite'] as bool? ?? false,
        source: j['source'] as String?,
        sourceJpg: j['sourceJpg'] as String?,
        takenAt: (j['takenAt'] as num?)?.toInt() ?? 0,
        cardSize: (j['cardSize'] as num?)?.toInt() ?? 0,
        cleanedFromCard: j['cleanedFromCard'] as bool? ?? false,
        wanted: j['wanted'] as bool? ?? false,
        exifTime: j['exifTime'] as bool? ?? false,
        orientation: (j['orientation'] as num?)?.toInt() ?? 1,
        userTurns: (j['userTurns'] as num?)?.toInt() ?? 0,
      );
}

/// The received-photos list on disk (newest first), so it survives disconnects and app restarts.
class PhotoStore {
  static const keep = 100000; // shots with their original: no real limit (the original lives in the gallery)
  static const keepPreviews = 1000; // preview-only shots, cached from the card for browsing
  late final Directory dir;
  late final File _index;

  Future<List<Received>> open() async {
    dir = Directory('${(await getApplicationDocumentsDirectory()).path}/received');
    await dir.create(recursive: true);
    _index = File('${dir.path}/index.json');
    if (!await _index.exists()) return [];
    try {
      final list = (jsonDecode(await _index.readAsString()) as List).cast<Map<String, dynamic>>();
      final out = <Received>[];
      for (final j in list) {
        final r = Received.fromJson(j);
        if (r.originalPath != null && !File(r.originalPath!).existsSync()) r.originalPath = null;
        if (r.previewPath != null && !File(r.previewPath!).existsSync()) r.previewPath = null;
        if (r.previewPath != null || r.originalPath != null) out.add(r);
      }
      out.sort((a, b) => b.sortTime.compareTo(a.sortTime));
      return out;
    } catch (_) {
      return [];
    }
  }

  /// the app's own folder: only files in here are ever deleted (an original may live in the gallery instead)
  bool owns(String path) => path.startsWith(dir.path);

  /// drop one entry and its files
  Future<void> remove(List<Received> photos, Received r) async {
    photos.remove(r);
    for (final p in [r.previewPath, r.originalPath]) {
      if (p != null && owns(p)) {
        try {
          await File(p).delete();
        } catch (_) {}
      }
    }
  }

  /// every entry gets a preview to draw its thumbnail from: one without (an original that came alone) has it cut out
  /// of the original, off the UI thread. Without it the grid decoded the whole 24 MP original for each cell.
  Future<bool> fillPreviews(List<Received> photos) async {
    var changed = false;
    for (final r in List<Received>.of(photos)) {
      if (r.previewPath != null || r.originalPath == null) continue;
      final path = r.originalPath!;
      final pv = await Isolate.run(() {
        try {
          return mpfPreview(path);
        } catch (_) {
          return null;
        }
      });
      if (pv == null) continue;
      r.previewPath = await write(r.id, '_preview.jpg', pv);
      changed = true;
    }
    return changed; // the caller saves the list
  }

  /// shooting times from the originals' EXIF, for the order of "Tether 사진" (once per entry, off the UI thread)
  Future<bool> fillTimes(List<Received> photos) async {
    var changed = false;
    for (final r in List<Received>.of(photos)) {
      if (r.exifTime || r.originalPath == null) continue;
      final path = r.originalPath!;
      final t = await Isolate.run(() {
        try {
          return exifTakenAt(path);
        } catch (_) {
          return null;
        }
      });
      r.exifTime = true; // tried: a file without EXIF time keeps the one it has
      if (t != null && t != r.takenAt) r.takenAt = t;
      changed = true;
    }
    if (changed) photos.sort((a, b) => b.sortTime.compareTo(a.sortTime));
    return changed; // the caller saves the list
  }

  /// the card's last listing, kept so "SD 카드" can be browsed (and picked from) with the camera away
  File get _cardList => File('${dir.path}/card_list.json');

  Future<void> saveCardList(List<PhotoEvent> shots) async {
    try {
      final tmp = File('${_cardList.path}.tmp');
      await tmp.writeAsString(jsonEncode([for (final e in shots) e.toListJson()]), flush: true);
      await tmp.rename(_cardList.path);
    } catch (_) {}
  }

  Future<List<PhotoEvent>> loadCardList() async {
    try {
      final list = (jsonDecode(await _cardList.readAsString()) as List).cast<Map<String, dynamic>>();
      return [for (final j in list) PhotoEvent.fromList(j)];
    } catch (_) {
      return [];
    }
  }

  File fileFor(String id, String suffix) => File('${dir.path}/$id$suffix');

  Future<String> write(String id, String suffix, Uint8List data) async {
    final f = fileFor(id, suffix);
    await f.writeAsBytes(data, flush: true);
    return f.path;
  }

  /// persist the list, dropping (and deleting the files of) the oldest past [keep] originals and [keepPreviews]
  /// preview-only shots: background previews never push an original out
  Future<void> save(List<Received> photos) async {
    var originals = 0, previews = 0;
    final drop = <Received>[];
    for (final p in photos) {
      if (p.original ? ++originals > keep : ++previews > keepPreviews) drop.add(p);
    }
    for (final old in drop) {
      photos.remove(old);
      for (final p in [old.previewPath, old.originalPath]) {
        if (p != null && owns(p)) {
          try {
            await File(p).delete();
          } catch (_) {}
        }
      }
    }
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final p in photos) p.toJson()]), flush: true);
    await tmp.rename(_index.path);
  }
}
