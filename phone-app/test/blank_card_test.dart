import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/ui_parts.dart';

void main() {
  for (final two in [false, true]) {
    testWidgets('blank compact card fits (twoRows: $two)', (t) async {
      await t.binding.setSurfaceSize(const Size(380, 400));
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SizedBox(width: 260, child: CameraCard(state: null, onOp: (_) async => null, model: '', compact: true, twoRows: two))),
      ));
      final err = t.takeException();
      if (err is FlutterError) debugPrint(err.toStringDeep());
      expect(err, isNull);
    });
  }
}
