import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/camera_client.dart';
import 'package:tether_phone/gallery_page.dart';
import 'package:tether_phone/photo_store.dart';

void main() {
  testWidgets('long-press and slide picks every shot passed over', (t) async {
    final shots = [for (var i = 0; i < 30; i++) PhotoEvent('DSC$i', preview: 'DCIM/100MSDCF/DSC$i.JPG', jpg: 'DCIM/100MSDCF/DSC$i.JPG')];
    final picks = <String>{};
    await t.binding.setSurfaceSize(const Size(400, 800)); // 3 columns of ~131 px
    await t.pumpWidget(MaterialApp(
      home: GalleryPage(
        photos: const <Received>[],
        changes: ValueNotifier(0),
        client: () => null,
        openReceived: (_) {},
        importOne: (e, {required originals}) async {},
        cachedPreview: (_) => null,
        turnsFor: (_) => 0,
        rotate: (_) {},
        cleanableCount: () => 0,
        cleanAll: () async => 0,
        autoClean: () => true,
        setAutoClean: (_) async {},
        cardShots: () => shots,
        deleteShots: (_) async {},
        deleteReceived: (_, _) async {},
        refreshCard: () async => shots,
        cardThumb: (e) => Container(color: Colors.grey, child: Text(e.name)),
        picks: picks,
        setPicks: (k, on) => on ? picks.addAll(k) : picks.removeAll(k),
        fetchPicks: () async {},
        transferBar: () => const SizedBox.shrink(),
      ),
    ));
    await t.tap(find.textContaining('SD 카드').first);
    await t.pumpAndSettle();
    // press on DSC0 (top left), slide down two rows to DSC7 (middle of row 3): DSC0..DSC7 = 8 shots
    final g = await t.startGesture(t.getCenter(find.text('DSC0')));
    await t.pump(const Duration(milliseconds: 700));
    await g.moveTo(t.getCenter(find.text('DSC4')));
    await t.pump();
    await g.moveTo(t.getCenter(find.text('DSC7')));
    await t.pump();
    await g.up();
    await t.pump();
    expect(find.text('8장 선택'), findsOneWidget);
    expect(find.text('8장 받기 예약'), findsOneWidget);
  });
  testWidgets('a sideways swipe picks without a long press', (t) async {
    final shots = [for (var i = 0; i < 30; i++) PhotoEvent('DSC$i', preview: 'DCIM/100MSDCF/DSC$i.JPG', jpg: 'DCIM/100MSDCF/DSC$i.JPG')];
    final picks = <String>{};
    await t.binding.setSurfaceSize(const Size(400, 800)); // 3 columns of ~131 px
    await t.pumpWidget(MaterialApp(
      home: GalleryPage(
        photos: const <Received>[],
        changes: ValueNotifier(0),
        client: () => null,
        openReceived: (_) {},
        importOne: (e, {required originals}) async {},
        cachedPreview: (_) => null,
        turnsFor: (_) => 0,
        rotate: (_) {},
        cleanableCount: () => 0,
        cleanAll: () async => 0,
        autoClean: () => true,
        setAutoClean: (_) async {},
        cardShots: () => shots,
        deleteShots: (_) async {},
        deleteReceived: (_, _) async {},
        refreshCard: () async => shots,
        cardThumb: (e) => Container(color: Colors.grey, child: Text(e.name)),
        picks: picks,
        setPicks: (k, on) => on ? picks.addAll(k) : picks.removeAll(k),
        fetchPicks: () async {},
        transferBar: () => const SizedBox.shrink(),
      ),
    ));
    await t.tap(find.textContaining('SD 카드').first);
    await t.pumpAndSettle();
    // press on DSC0 (top left), slide down two rows to DSC7 (middle of row 3): DSC0..DSC7 = 8 shots
    final g = await t.startGesture(t.getCenter(find.text('DSC0')));
    await g.moveBy(const Offset(40, 0)); // sideways first: selecting, not scrolling
    await t.pump();
    await g.moveTo(t.getCenter(find.text('DSC4')));
    await t.pump();
    await g.moveTo(t.getCenter(find.text('DSC7')));
    await t.pump();
    await g.up();
    await t.pump();
    expect(find.text('8장 선택'), findsOneWidget);
    expect(find.text('8장 받기 예약'), findsOneWidget);
  });
}
