import 'package:flutter/material.dart';

/// Bottom sheet: self-timer, interval, exposure bracketing (all run on the camera) and manual focus nudges.
class ShootSheet extends StatefulWidget {
  final Future<void> Function(String path, Map<String, String> q) command;
  final double evStep; // exposure compensation per index, e.g. 0.333
  final bool inline; // inside the side panel rather than a bottom sheet
  const ShootSheet({super.key, required this.command, required this.evStep, this.inline = false});

  @override
  State<ShootSheet> createState() => _ShootSheetState();
}

class _ShootSheetState extends State<ShootSheet> {
  int _sec = 5, _count = 20, _bracketN = 3;
  double _bracketEv = 1.0;

  Future<void> _run(String path, Map<String, String> q) async {
    await widget.command(path, q);
    if (mounted && !widget.inline) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.evStep <= 0 ? 1 / 3 : widget.evStep;
    final evIdx = (_bracketEv / step).round().clamp(1, 9);
    final body = Padding(
        padding: widget.inline ? EdgeInsets.zero : const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('셀프타이머'),
          Wrap(spacing: 8, children: [
            for (final s in [2, 5, 10]) ActionChip(label: Text('$s초'), onPressed: () => _run('/timer', {'s': '$s'})),
          ]),
          const Divider(height: 32),
          _title('인터벌 촬영'),
          Row(children: [
            const SizedBox(width: 56, child: Text('간격')),
            Expanded(
              child: Slider(
                value: _sec.toDouble(), min: 1, max: 60, divisions: 59, label: '$_sec초',
                onChanged: (v) => setState(() => _sec = v.round()),
              ),
            ),
            SizedBox(width: 48, child: Text('$_sec초', textAlign: TextAlign.right)),
          ]),
          Row(children: [
            const SizedBox(width: 56, child: Text('장수')),
            IconButton(onPressed: _count > 2 ? () => setState(() => _count -= _count > 20 ? 10 : 1) : null, icon: const Icon(Icons.remove)),
            Expanded(child: Text('$_count장', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16))),
            IconButton(onPressed: _count < 999 ? () => setState(() => _count += _count >= 20 ? 10 : 1) : null, icon: const Icon(Icons.add)),
          ]),
          Text('약 ${_fmt(_sec * _count)} 걸려요. 원본 전송이 밀리면 간격이 조금 늘어날 수 있어요.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => _run('/interval', {'count': '$_count', 'sec': '$_sec'}),
            icon: const Icon(Icons.timelapse),
            label: const Text('인터벌 시작'),
          ),
          const Divider(height: 32),
          _title('노출 브라케팅'),
          Wrap(spacing: 8, children: [
            for (final n in [3, 5])
              ChoiceChip(label: Text('$n장'), selected: _bracketN == n, onSelected: (_) => setState(() => _bracketN = n)),
            const SizedBox(width: 12),
            for (final ev in [1 / 3, 2 / 3, 1.0, 2.0])
              ChoiceChip(
                label: Text('${ev.toStringAsFixed(ev == ev.roundToDouble() ? 0 : 1)} EV'),
                selected: (_bracketEv - ev).abs() < 0.01,
                onSelected: (_) => setState(() => _bracketEv = ev),
              ),
          ]),
          const Text('P·A·S 모드, 또는 M 모드에서 ISO AUTO일 때 노출이 달라져요.', style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => _run('/bracket', {'count': '$_bracketN', 'step': '$evIdx'}),
            icon: const Icon(Icons.exposure),
            label: Text('브라케팅 $_bracketN장 촬영'),
          ),
          const Divider(height: 32),
          _title('수동 초점 (실험 기능)'),
          const Text('카메라가 MF일 때 써요. 누를 때마다 조금씩 움직여요.', style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _mf('가까이 크게', Icons.keyboard_double_arrow_left, -2),
            _mf('가까이', Icons.chevron_left, -1),
            _mf('멀리', Icons.chevron_right, 1),
            _mf('멀리 크게', Icons.keyboard_double_arrow_right, 2),
          ]),
        ]),
      );
    return widget.inline ? body : SafeArea(child: SingleChildScrollView(child: body));
  }

  Widget _mf(String label, IconData icon, int d) => Column(children: [
        IconButton.filledTonal(onPressed: () => widget.command('/mf', {'d': '$d'}), icon: Icon(icon)),
        Text(label, style: const TextStyle(fontSize: 11)),
      ]);

  Widget _title(String t) =>
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)));

  static String _fmt(int s) => s < 60 ? '$s초' : s < 3600 ? '${s ~/ 60}분 ${s % 60}초' : '${s ~/ 3600}시간 ${(s % 3600) ~/ 60}분';
}
