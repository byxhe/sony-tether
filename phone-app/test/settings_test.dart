import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether_phone/camera_settings.dart';

Map<String, dynamic> _kind(String title, List<String> values, String value) =>
    {'title': title, 'value': value, 'values': values, 'names': values, 'labels': values};

void main() {
  final settings = <String, dynamic>{
    'type': 'settings',
    'silent': true,
    'focus': _kind('초점 모드', ['af-s', 'af-a', 'af-c', 'dmf', 'mf'], 'af-c'),
    'area': _kind('초점 영역', ['multi', 'center', 'flex-spot', 'local', 'spot', 'wide'], 'wide'),
    'metering': _kind('측광 모드', ['multi', 'center-weighted', 'center-spot', 'entire-screen-average', 'highlight-weighted'], 'multi'),
    'drive': _kind('드라이브 모드', ['single', 'burst', 'bracket'], 'burst'),
    'wb': _kind('화이트 밸런스', ['auto', 'daylight', 'shade', 'cloudy-daylight', 'incandescent'], 'daylight'),
    'dro': _kind('DRO/자동 HDR', ['off', 'auto', 'on'], 'auto'),
    'effect': _kind('픽처 이펙트', ['off', 'toy-camera', 'pop-color', 'posterization'], 'off'),
  };

  for (final width in [300.0, 360.0, 600.0]) {
    testWidgets('settings panel fits at $width px, closed and open', (t) async {
      String? set;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: CameraSettingsPanel(settings: settings, onSet: (k, v) async => set = '$k:$v'),
            ),
          ),
        ),
      ));
      expect(t.takeException(), isNull);
      for (final title in ['측광 모드', '초점 영역', '드라이브 모드', '픽처 이펙트']) {
        await t.tap(find.text(title).first);
        await t.pump();
        expect(t.takeException(), isNull);
      }
      await t.tap(find.text('조용한 촬영'));
      await t.pump();
      expect(set, 'silent:false');
    });
  }
}
