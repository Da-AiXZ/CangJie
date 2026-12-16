import 'package:material_ui/material_ui.dart';

/// Design tokens and motion curves matching `仓颉UI原型.html`.
abstract final class CangjieColors {
  static const Color bg = Color(0xFFF4F4F6);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color drawerLeftBg = Color(0xFFF6F6F7);
  static const Color drawerRightBg = Color(0xFFF7F7F8);
  static const Color sheetSecondaryBg = Color(0xFFF3F3F5);
  static const Color subSurface = Color(0xFFFBFBFB);
  static const Color inputSurface = Color(0xFFF7F7F9);

  static const Color line = Color.fromRGBO(0, 0, 0, 0.07);
  static const Color lineStrong = Color.fromRGBO(0, 0, 0, 0.11);
  static const Color lineSoft = Color.fromRGBO(0, 0, 0, 0.045);

  static const Color t1 = Color(0xFF0B0B0E);
  static const Color t2 = Color(0xFF6A6A75);
  static const Color t3 = Color(0xFFA0A0AB);

  static const Color fill = Color.fromRGBO(0, 0, 0, 0.045);
  static const Color fillStrong = Color.fromRGBO(0, 0, 0, 0.08);
  static const Color userBubble = Color(0xFFE7E7EA);

  static const Color acc = Color(0xFF12A594);
  static const Color accBg = Color.fromRGBO(18, 165, 148, 0.11);
  static const Color accText = Color(0xFF0C7D70);

  static const Color warnBg = Color.fromRGBO(224, 160, 48, 0.14);
  static const Color warnText = Color(0xFF9A6A12);

  static const Color danger = Color(0xFFDC2626);
  static const Color dangerBg = Color.fromRGBO(220, 38, 38, 0.09);
  static const Color darkBtn = Color(0xFF101014);
}

/// Exact CSS cubic-bezier curves translated to Flutter [Curve]s.
abstract final class CangjieCurves {
  /// `--ease`: cubic-bezier(.22, 1, .36, 1)
  static const Curve ease = Cubic(0.22, 1.0, 0.36, 1.0);

  /// `--ease-ios`: cubic-bezier(.32, .72, 0, 1)
  static const Curve easeIos = Cubic(0.32, 0.72, 0.0, 1.0);

  /// `--spring`: cubic-bezier(.34, 1.28, .5, 1) — use for transform/scale only.
  static const Curve spring = Cubic(0.34, 1.28, 0.5, 1.0);
}

/// Shared box shadows matching the prototype elevation language.
abstract final class CangjieShadows {
  static const List<BoxShadow> pill = [
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.05),
      blurRadius: 2,
      offset: Offset(0, 1),
    ),
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.05),
      blurRadius: 16,
      offset: Offset(0, 5),
    ),
  ];

  static const List<BoxShadow> composer = [
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.04),
      blurRadius: 3,
      offset: Offset(0, 1),
    ),
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.055),
      blurRadius: 28,
      offset: Offset(0, 10),
    ),
  ];

  static const List<BoxShadow> composerFocused = [
    BoxShadow(
      color: Color.fromRGBO(0, 0, 0, 0.05),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.10),
      blurRadius: 40,
      offset: Offset(0, 18),
    ),
  ];

  static const List<BoxShadow> card = [
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.03),
      blurRadius: 2,
      offset: Offset(0, 1),
    ),
  ];

  static const List<BoxShadow> floating = [
    BoxShadow(
      color: Color.fromRGBO(20, 22, 30, 0.20),
      blurRadius: 50,
      offset: Offset(0, 22),
    ),
    BoxShadow(
      color: Color.fromRGBO(0, 0, 0, 0.06),
      blurRadius: 10,
      offset: Offset(0, 3),
    ),
  ];
}

/// Serif text style helper for Chinese novel reading & prose excerpts.
TextStyle cangjieSerifStyle({
  double fontSize = 16.5,
  double height = 1.98,
  Color color = const Color(0xFF1C1C22),
  double letterSpacing = 0.2,
}) {
  return TextStyle(
    fontFamily: 'serif',
    fontFamilyFallback: const [
      'Noto Serif CJK SC',
      'Source Han Serif SC',
      'Songti SC',
      'STSong',
    ],
    fontSize: fontSize,
    height: height,
    color: color,
    letterSpacing: letterSpacing,
  );
}
