import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/dial.dart';
import 'package:tether_phone/ui_parts.dart';

void main() {
  testWidgets('a fast drag sends one multi-notch shutter op and learns the direction', (t) async {
    var shutter = '1/250';
    final ops = <String>[];
    Map<String, dynamic> st() => {
          'aperture': 560, 'shutter': shutter, 'iso': 400, 'isoList': [0, 100, 200, 400, 800], 'ev': 0, 'evMin': -9,
          'evMax': 9, 'evStep': 0.3333, 'wb': 'auto', 'wbList': ['auto', 'daylight'], 'scene': 'manual-exposure',
          'ssMin': '30"', 'ssMax': '1/4000', 'apMin': 350, 'apMax': 2200,
        };
    // a camera where "+" makes the shutter SLOWER, the opposite of the dial's first guess
    Future<Map<String, dynamic>?> onOp(String op) async {
      ops.add(op);
      final m = RegExp(r'^ss([+-])(\d*)$').firstMatch(op)!;
      final n = m.group(2)!.isEmpty ? 1 : int.parse(m.group(2)!);
      final i = shutterSpeeds.indexOf(shutter) + (m.group(1) == '+' ? -n : n);
      shutter = shutterSpeeds[i];
      return st();
    }

    late StateSetter rebuild;
    await t.binding.setSurfaceSize(const Size(360, 400));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (c, set) {
          rebuild = set;
          return CameraCard(state: st(), onOp: (op) async {
            final r = await onOp(op);
            rebuild(() {});
            return r;
          }, model: 'ILCE-6500', compact: true, multiStep: true);
        }),
      ),
    ));
    // drag the dial 3 values to the left: 1/250 -> 1/500 wanted
    await t.drag(find.byType(ScaleDial), const Offset(-132, 0));
    await t.pumpAndSettle();
    expect(shutter, '1/500', reason: 'ops: $ops');
    expect(ops.first, 'ss+3');
  });

  testWidgets('the AUTO chip resets ISO instead of stepping the dial', (t) async {
    final steps = <int>[];
    var resets = 0;
    await t.binding.setSurfaceSize(const Size(360, 200));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ScaleDial(
          title: 'ISO',
          labels: const ['Auto', '100', '200', '400'],
          index: 3,
          fallback: '400',
          onStep: steps.add,
          resetLabel: 'AUTO',
          onReset: () => resets++,
        ),
      ),
    ));
    await t.tap(find.text('AUTO'));
    await t.pump(const Duration(milliseconds: 500));
    expect(resets, 1);
    expect(steps, isEmpty);
  });
}
