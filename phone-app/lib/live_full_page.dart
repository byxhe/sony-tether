import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'float_shutter.dart';
import 'live_assist.dart';

/// Live view on the whole screen: the frame, the live-view aids chosen on the main screen (no settings in here),
/// tap to focus, and the floating shutter when it is on. Back (gesture or button) leaves.
class LiveFullPage extends StatefulWidget {
  final ValueListenable<Uint8List?> frame;
  final Size Function() frameSize;
  final AssistOptions assist;
  final ValueListenable<Analysis?> analysis;
  final Future<void> Function(double x, double y) focus; // 0..1 across the frame
  final FloatShutter shutter;

  const LiveFullPage({
    super.key,
    required this.frame,
    required this.frameSize,
    required this.assist,
    required this.analysis,
    required this.focus,
    required this.shutter,
  });

  @override
  State<LiveFullPage> createState() => _LiveFullPageState();
}

class _LiveFullPageState extends State<LiveFullPage> {
  Offset? _mark; // 0..1 within the frame, while the focus frame shows
  Timer? _markTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _markTimer?.cancel();
    super.dispose();
  }

  void _tap(Offset local, Size box) {
    final r = containRect(widget.frameSize(), box);
    if (!r.contains(local)) return;
    final x = (local.dx - r.left) / r.width, y = (local.dy - r.top) / r.height;
    _markTimer?.cancel();
    setState(() => _mark = Offset(x, y));
    _markTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _mark = null);
    });
    widget.focus(x, y);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return Stack(fit: StackFit.expand, children: [
          ValueListenableBuilder<Uint8List?>(
            valueListenable: widget.frame,
            builder: (_, f, _) => GestureDetector(
              onTapUp: (d) => _tap(d.localPosition, size),
              child: f == null
                  ? const Center(child: Text('라이브 뷰를 기다리는 중…', style: TextStyle(color: Colors.white54)))
                  : Image.memory(f, gaplessPlayback: true, fit: BoxFit.contain),
            ),
          ),
          IgnorePointer(
            child: ValueListenableBuilder<Analysis?>(
              valueListenable: widget.analysis,
              builder: (_, a, _) => CustomPaint(painter: AssistPainter(containRect(widget.frameSize(), size), widget.assist, a)),
            ),
          ),
          if (_mark != null)
            Builder(builder: (_) {
              final r = containRect(widget.frameSize(), size);
              return Positioned(
                left: r.left + r.width * _mark!.dx - 32,
                top: r.top + r.height * _mark!.dy - 32,
                child: IgnorePointer(
                  child: Container(width: 64, height: 64, decoration: BoxDecoration(border: Border.all(color: const Color(0xff4cd964), width: 2))),
                ),
              );
            }),
          FloatShutterLayer(ctl: widget.shutter),
        ]);
      }),
    );
  }
}
