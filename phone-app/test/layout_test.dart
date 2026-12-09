import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/ui_parts.dart';

Map<String, dynamic> state(String scene) => {
      'type': 'exposure', 'aperture': 560, 'shutter': '1/1000', 'iso': 3200,
      'isoList': [0, 100, 200, 400, 800, 1600, 3200, 6400], 'ev': -3, 'evMin': -9, 'evMax': 9, 'evStep': 0.3333,
      'wb': 'cloudy-daylight', 'wbList': ['auto', 'daylight', 'cloudy-daylight', 'shade'], 'scene': scene,
      'sceneList': ['program-auto', 'aperture-priority', 'shutter-speed', 'manual-exposure'],
    };

void main() {
  // 170–230: the card beside the buttons in the side panel (cover screen on its side) and on the cover screen upright
  for (final width in [320.0, 360.0, 300.0 - 24, 250.0, 230.0, 200.0, 170.0, 150.0]) {
    for (final compact in [true]) {
      testWidgets('camera card fits at $width (compact: $compact)', (t) async {
        await t.binding.setSurfaceSize(Size(width, 400));
        await t.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: Column(children: [
                CameraCard(state: state('aperture-priority'), onOp: (_) async => null, model: 'ILCE-6500', compact: compact),
              ]),
            ),
          ),
        ));
        expect(t.takeException(), isNull);
      });
    }
  }
}
