import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether_phone/main.dart';

/// The whole main screen at the Fold's four shapes: nothing may overflow. No camera: it shows the empty state.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => '/tmp/tether-test');
    m.setMockMethodCallHandler(const MethodChannel('tether/gallery'), (c) async => c.method == 'savedItems' || c.method == 'savedNames' ? <Object>[] : null);
  });

  const shapes = {
    'cover upright': Size(400, 900),
    'cover on its side': Size(900, 400),
    'inner upright': Size(860, 960),
    'inner on its side': Size(1100, 860),
    // ordinary phones and a tablet, for selling beyond the Fold
    'small phone upright': Size(360, 780),
    'phone upright': Size(412, 915),
    'phone on its side': Size(915, 412),
    'small phone on its side': Size(780, 360),
    'tablet upright': Size(800, 1280),
    'tablet on its side': Size(1280, 800),
  };
  for (final e in shapes.entries) {
    testWidgets('main screen fits, liquid glass: ${e.key}', (t) async {
      SharedPreferences.setMockInitialValues({'theme': 'liquid'});
      await t.binding.setSurfaceSize(e.value);
      await t.pumpWidget(const TetherApp());
      await t.pump(const Duration(milliseconds: 300));
      final err = t.takeException();
      if (err is FlutterError) debugPrint(err.toStringDeep());
      expect(err, isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 12));
    });
    testWidgets('main screen fits: ${e.key}', (t) async {
      await t.binding.setSurfaceSize(e.value);
      await t.pumpWidget(const TetherApp());
      await t.pump(const Duration(milliseconds: 300));
      final err = t.takeException();
      if (err is FlutterError) debugPrint(err.toStringDeep());
      expect(err, isNull);
      await t.pumpWidget(const SizedBox()); // stop the connect loop's timers
      await t.pump(const Duration(seconds: 12));
    });
  }
}
