import 'package:flutter/material.dart';

/// Aperture / shutter / ISO / EV steppers and a white-balance menu, driven by the camera's /exposure state.
class ExposureBar extends StatelessWidget {
  final Map<String, dynamic>? state;
  final void Function(String op) onOp;
  final bool vertical; // a labelled column for the side panel
  const ExposureBar({super.key, required this.state, required this.onOp, this.vertical = false});

  @override
  Widget build(BuildContext context) {
    final s = state;
    if (s == null) return const SizedBox(height: 56);
    if (s['error'] != null && s['aperture'] == null) {
      return SizedBox(height: 56, child: Center(child: Text('노출 정보를 못 읽었어요: ${s['error']}', style: const TextStyle(fontSize: 12))));
    }
    final isoList = (s['isoList'] as List? ?? const []).cast<num>().map((e) => e.toInt()).toList();
    final iso = (s['iso'] as num?)?.toInt() ?? 0;
    final isoIdx = isoList.indexOf(iso);
    final ev = (s['ev'] as num?)?.toInt() ?? 0;
    final evMin = (s['evMin'] as num?)?.toInt() ?? 0, evMax = (s['evMax'] as num?)?.toInt() ?? 0;
    final evStep = (s['evStep'] as num?)?.toDouble() ?? 0;
    final wbList = (s['wbList'] as List? ?? const []).cast<String>();

    final ap = _Stepper(label: _aperture(s['aperture']), onMinus: () => onOp('ap-'), onPlus: () => onOp('ap+'));
    final ss = _Stepper(label: s['shutter'] as String? ?? '?', onMinus: () => onOp('ss-'), onPlus: () => onOp('ss+'));
    final isoW = _Stepper(
      label: iso == 0 ? 'ISO AUTO' : 'ISO $iso',
      onMinus: isoIdx > 0 ? () => onOp('iso=${isoList[isoIdx - 1]}') : null,
      onPlus: isoIdx >= 0 && isoIdx < isoList.length - 1 ? () => onOp('iso=${isoList[isoIdx + 1]}') : null,
    );
    final evW = _Stepper(
      label: _ev(ev * evStep),
      onMinus: ev > evMin ? () => onOp('ev=${ev - 1}') : null,
      onPlus: ev < evMax ? () => onOp('ev=${ev + 1}') : null,
    );
    final wb = PopupMenuButton<String>(
      tooltip: '화이트밸런스',
      onSelected: (v) => onOp('wb=$v'),
      itemBuilder: (_) => [for (final w in wbList) PopupMenuItem(value: w, child: Text(_wbName(w)))],
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Text(vertical ? _wbName('${s['wb']}') : 'WB\n${_wbName('${s['wb']}')}',
            textAlign: TextAlign.center, style: TextStyle(fontSize: vertical ? 13 : 11, fontWeight: FontWeight.w600)),
      ),
    );

    if (vertical) {
      Widget row(String name, Widget w) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              SizedBox(width: 72, child: Text(name, style: const TextStyle(color: Colors.white54, fontSize: 13))),
              const Spacer(),
              w,
            ]),
          );
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (s['scene'] != null) row('모드', Padding(padding: const EdgeInsets.all(8), child: Text(_mode('${s['scene']}')))),
        row('조리개', ap),
        row('셔터', ss),
        row('ISO', isoW),
        row('노출 보정', evW),
        row('WB', wb),
      ]);
    }
    return SizedBox(
      height: 56,
      child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [ap, ss, isoW, evW, wb])),
    );
  }

  static String _mode(String scene) => switch (scene) {
        'manual-exposure' => 'M',
        'aperture-priority' => 'A',
        'shutter-speed' => 'S',
        'program-auto' => 'P',
        _ => scene.toUpperCase(),
      };

  static String _wbName(String w) => switch (w) {
        'auto' => '자동',
        'daylight' => '태양광',
        'cloudy-daylight' => '흐림',
        'shade' => '그늘',
        'incandescent' => '백열등',
        'fluorescent' => '형광등',
        'flash' => '플래시',
        _ => w,
      };

  /// the camera reports aperture as F-number x 100 (280 = F2.8)
  static String _aperture(dynamic raw) {
    final v = (raw as num?)?.toInt() ?? 0;
    if (v <= 0) return 'F--';
    final f = v >= 100 ? v / 100 : v / 10;
    return 'F${f.toStringAsFixed(f < 10 ? 1 : 0)}';
  }

  static String _ev(double v) {
    if (v.abs() < 0.05) return '±0.0';
    return '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}';
  }
}

class _Stepper extends StatelessWidget {
  final String label;
  final VoidCallback? onMinus, onPlus;
  const _Stepper({required this.label, this.onMinus, this.onPlus});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(visualDensity: VisualDensity.compact, iconSize: 18, onPressed: onMinus, icon: const Icon(Icons.remove)),
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        IconButton(visualDensity: VisualDensity.compact, iconSize: 18, onPressed: onPlus, icon: const Icon(Icons.add)),
      ]);
}
