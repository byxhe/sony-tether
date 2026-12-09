import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The app's looks. Every theme keeps the same layout: only colours and surfaces change. A new theme is one more
/// [AppTheme] in [AppTheme.all]; the rest of the app reads the current one through [appTheme] and [surface].
class AppTheme {
  final String id, name;
  final Color panelBg, cardBg, accent, dim, line;
  /// surfaces are translucent glass over a blur of what is behind them (Liquid Glass, iOS 26 / 27)
  final bool glass;
  /// a deep blur of the shown photo fills the screen behind the panels (never over the photo itself)
  final bool photoWash;
  /// corner radius of cards; pills and round buttons are always fully round
  final double radius;
  /// the shutter as iOS draws it: a white ring around a white disc
  final bool whiteShutter;

  const AppTheme({
    required this.id,
    required this.name,
    required this.panelBg,
    required this.cardBg,
    required this.accent,
    required this.dim,
    required this.line,
    this.glass = false,
    this.photoWash = false,
    this.radius = 12,
    this.whiteShutter = false,
  });

  /// the look the app has had so far
  static const basic = AppTheme(
    id: 'basic',
    name: '기본',
    panelBg: Color(0xff1b1b1d),
    cardBg: Color(0xff26262a),
    accent: Color(0xffff8a3d),
    dim: Color(0xff8e8e93),
    line: Color(0xff5a5a5e),
  );

  /// iOS 27 Liquid Glass: glass panels, rounder corners, a white shutter, the photo's colours glowing behind
  static const liquid = AppTheme(
    id: 'liquid',
    name: '리퀴드 글래스',
    panelBg: Color(0x00000000),
    cardBg: Color(0x17ffffff),
    accent: Color(0xffff9f45),
    dim: Color(0x99ebebf5),
    line: Color(0x33ffffff),
    glass: true,
    photoWash: true,
    radius: 18,
    whiteShutter: true,
  );

  static const all = [basic, liquid];

  static AppTheme byId(String? id) => all.firstWhere((t) => t.id == id, orElse: () => basic);
}

/// the theme in use; the app rebuilds when it changes
final ValueNotifier<AppTheme> appTheme = ValueNotifier(AppTheme.basic);

/// A card, pill or round button's background in the current theme: flat in [AppTheme.basic], glass in
/// [AppTheme.liquid]. [selected] draws it in the accent; [radius] null means the theme's card radius.
Widget surface({
  required Widget child,
  double? radius,
  bool selected = false,
  bool circle = false,
  EdgeInsetsGeometry? padding,
  Color? flatColor,
  Color? flatBorder,
  double? width,
  double? height,
}) {
  final t = appTheme.value;
  final r = circle ? null : BorderRadius.circular(radius ?? t.radius);
  final shape = circle ? BoxShape.circle : BoxShape.rectangle;
  if (!t.glass) {
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: r,
        color: selected ? t.accent.withValues(alpha: 0.18) : (flatColor ?? t.cardBg),
        border: selected
            ? Border.all(color: t.accent)
            : (flatBorder == null ? null : Border.all(color: flatBorder)),
      ),
      child: child,
    );
  }
  // glass: blur what is behind, a faint white body lighter at the top (the lit edge), a hairline rim
  final body = Container(
    width: width,
    height: height,
    padding: padding,
    decoration: BoxDecoration(
      shape: shape,
      borderRadius: r,
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: selected
            ? [t.accent.withValues(alpha: 0.26), t.accent.withValues(alpha: 0.14)]
            : const [Color(0x2affffff), Color(0x0fffffff)],
      ),
      border: Border.all(color: selected ? t.accent.withValues(alpha: 0.75) : const Color(0x38ffffff), width: 0.6),
    ),
    child: child,
  );
  final filter = BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: body);
  return circle ? ClipOval(child: filter) : ClipRRect(borderRadius: r!, child: filter);
}
