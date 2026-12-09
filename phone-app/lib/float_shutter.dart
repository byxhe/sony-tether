import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ui_parts.dart' show accent;

/// The full-screen shutter: on or off, and where the user dragged it (fractions of the screen). Both remembered.
/// Off until the user turns it on in the full-screen photo's info panel.
class FloatShutter extends ChangeNotifier {
  final VoidCallback shoot;
  final ValueListenable<bool> busy;
  bool on = false;
  Offset at = const Offset(0.85, 0.75);

  FloatShutter({required this.shoot, required this.busy});

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    on = p.getBool('floatShutter') ?? false;
    at = Offset(p.getDouble('floatShutterX') ?? at.dx, p.getDouble('floatShutterY') ?? at.dy);
    notifyListeners();
  }

  Future<void> setOn(bool v) async {
    on = v;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool('floatShutter', v);
  }

  void moveTo(Offset frac) {
    at = Offset(frac.dx.clamp(0.0, 1.0), frac.dy.clamp(0.0, 1.0));
    notifyListeners();
  }

  Future<void> savePosition() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('floatShutterX', at.dx);
    await p.setDouble('floatShutterY', at.dy);
  }
}

/// The see-through shutter button over a full-screen picture, wherever the user put it. Fills its parent Stack.
class FloatShutterLayer extends StatelessWidget {
  final FloatShutter ctl;
  const FloatShutterLayer({super.key, required this.ctl});

  static const _size = 76.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([ctl, ctl.busy]),
        builder: (context, _) {
          if (!ctl.on) return const SizedBox.shrink();
          return LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            final left = (ctl.at.dx * w - _size / 2).clamp(0.0, w - _size);
            final top = (ctl.at.dy * h - _size / 2).clamp(0.0, h - _size);
            return Stack(children: [
              Positioned(
                left: left,
                top: top,
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    ctl.shoot();
                  },
                  onPanUpdate: (d) => ctl.moveTo(Offset((left + _size / 2 + d.delta.dx) / w, (top + _size / 2 + d.delta.dy) / h)),
                  onPanEnd: (_) => ctl.savePosition(),
                  child: Container(
                    width: _size,
                    height: _size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.75), width: 4),
                    ),
                    padding: const EdgeInsets.all(6),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: ctl.busy.value ? 0.15 : 0.4),
                      ),
                    ),
                  ),
                ),
              ),
            ]);
          });
        },
      );
}

/// the info panel's switch for it (only where the full-screen view was opened from the main screen)
class FloatShutterToggle extends StatelessWidget {
  final FloatShutter ctl;
  const FloatShutterToggle({super.key, required this.ctl});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ctl,
        builder: (context, _) => GestureDetector(
          onTap: () => ctl.setOn(!ctl.on),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: ctl.on ? accent.withValues(alpha: 0.2) : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ctl.on ? accent : Colors.white38),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.radio_button_checked, size: 16, color: ctl.on ? accent : Colors.white70),
              const SizedBox(width: 6),
              Text('플로팅 셔터 ${ctl.on ? '켬' : '끔'}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ctl.on ? accent : Colors.white70)),
            ]),
          ),
        ),
      );
}
