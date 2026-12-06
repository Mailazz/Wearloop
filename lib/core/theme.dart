import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class V {
  static const maroon = Color(0xFF6B0F28);
  static const ink = Color(0xFF111111);
  static const muted = Color(0xFF8A7A7E);
  static const fill = Color(0xFFF5F4F4);
  static const pinkCard = Color(0xFFFAF3F5);
  static const chipBorder = Color(0xFFE6D3D8);
  static const divider = Color(0xFFF0E6E9);
  static const white = Colors.white;
}

/// Montserrat text helper. Weights: 300, 400, 500, 600.
TextStyle ts(double size,
    {FontWeight w = FontWeight.w400,
    Color color = V.ink,
    double ls = 0,
    double? h,
    TextDecoration? deco}) {
  return GoogleFonts.montserrat(
    fontSize: size,
    fontWeight: w,
    color: color,
    letterSpacing: ls,
    height: h,
    decoration: deco,
  );
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
        seedColor: V.maroon, primary: V.maroon, surface: Colors.white),
    scaffoldBackgroundColor: Colors.white,
    splashFactory: InkRipple.splashFactory,
  );
  return base.copyWith(
    textTheme: GoogleFonts.montserratTextTheme(base.textTheme)
        .apply(bodyColor: V.ink, displayColor: V.ink),
    appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0),
    dialogTheme: DialogTheme(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    textSelectionTheme: const TextSelectionThemeData(
        cursorColor: V.maroon, selectionHandleColor: V.maroon),
  );
}
