/// Design tokens, taken from the photos: a blue hard court in hard sun.
///
/// Two surfaces. Screens you use before and during play are on court (blue,
/// photo running into the background). Screens you read afterwards are on
/// paper (white). Ball yellow marks the one thing to press or notice.
library;

import 'package:flutter/material.dart';

abstract final class RcColors {
  /// The court. Background before and during play, accents on paper.
  static const court = Color(0xFF164296);

  /// Raised areas on the court.
  static const courtLight = Color(0xFF2B57AE);

  /// Background after play, and text on the court.
  static const paper = Color(0xFFFFFFFF);

  /// Cards on paper.
  static const paperDim = Color(0xFFEFF3FA);

  /// Text on paper; panels over the camera picture.
  static const ink = Color(0xFF0A1730);
  static const inkDim = Color(0xFF52607A);

  /// Secondary text on the court.
  static const haze = Color(0xFFCBD9F5);

  /// Ball yellow. Fills, and text on court or ink. Never text on paper.
  static const ball = Color(0xFFDDF247);

  /// Needs work: on paper, and on the court.
  static const coral = Color(0xFFC43D27);
  static const coralLight = Color(0xFFFF9478);

  /// Dividers and inactive states on paper.
  static const rule = Color(0xFFD6DEEC);
}

abstract final class RcType {
  static const _tall = 'Sofia Sans Extra Condensed';
  static const _text = 'Sofia Sans';

  static const display = TextStyle(
    fontFamily: _tall,
    fontSize: 68,
    height: 0.9,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.7,
    color: RcColors.ink,
  );

  static const title = TextStyle(
    fontFamily: _tall,
    fontSize: 46,
    height: 0.95,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.4,
    color: RcColors.ink,
  );

  static const heading = TextStyle(
    fontFamily: _tall,
    fontSize: 30,
    height: 1,
    fontWeight: FontWeight.w800,
    color: RcColors.ink,
  );

  static const body = TextStyle(
    fontFamily: _text,
    fontSize: 17,
    height: 1.35,
    color: RcColors.ink,
  );

  static const bodyDim = TextStyle(
    fontFamily: _text,
    fontSize: 17,
    height: 1.35,
    color: RcColors.inkDim,
  );

  static const caption = TextStyle(
    fontFamily: _text,
    fontSize: 14,
    height: 1.3,
    color: RcColors.inkDim,
  );

  /// Scores, timers, counts.
  static const stat = TextStyle(
    fontFamily: _tall,
    fontSize: 24,
    height: 1,
    fontWeight: FontWeight.w700,
    fontFeatures: [FontFeature.tabularFigures()],
    color: RcColors.ink,
  );

  static const statHero = TextStyle(
    fontFamily: _tall,
    fontSize: 96,
    height: 0.8,
    fontWeight: FontWeight.w800,
    letterSpacing: -1,
    color: RcColors.ink,
  );
}

abstract final class RcDims {
  static const screenPadding = 20.0;
  static const radius = 22.0;
  static const corners = BorderRadius.all(Radius.circular(radius));

  /// Sheets that slide over a photo or the camera picture.
  static const panelCorners = BorderRadius.vertical(top: Radius.circular(32));
  static const hairline = 1.0;
}

ThemeData buildRallyCoachTheme() {
  const radius = BorderRadius.all(Radius.circular(RcDims.radius));
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: RcColors.paper,
    fontFamily: 'Sofia Sans',
    colorScheme: ColorScheme.fromSeed(
      seedColor: RcColors.court,
      brightness: Brightness.light,
      surface: RcColors.paper,
      primary: RcColors.court,
      secondary: RcColors.ball,
      error: RcColors.coral,
    ),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: RcColors.ink,
      displayColor: RcColors.ink,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: RcColors.court,
        textStyle: RcType.body.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: RcColors.rule,
      thickness: RcDims.hairline,
      space: RcDims.hairline,
    ),
    appBarTheme: const AppBarTheme(
      titleSpacing: 20,
      backgroundColor: RcColors.paper,
      foregroundColor: RcColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: RcType.heading,
    ),
    cardTheme: const CardThemeData(
      color: RcColors.paperDim,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: RcColors.ink,
      contentTextStyle: TextStyle(
        fontFamily: 'Sofia Sans',
        color: RcColors.paper,
      ),
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
  );
}
