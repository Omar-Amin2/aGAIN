import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_palette.dart';
import 'backdrop.dart';

/// Radii follow hierarchy: large panels are softest, controls are tighter.
class AppRadii {
  AppRadii._();
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double pill = 999;
}

/// Type families. Big Shoulders (condensed, signage-like, echoing the stencil
/// numbers on plates) for titles and numbers; Barlow for everything else.
class AppType {
  AppType._();
  static const display = 'BigShoulders';
  static const body = 'Barlow';

  /// Large condensed numerals for weights, reps, timers and stats.
  static TextStyle numeral(double size, {Color? color}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w800,
        fontSize: size,
        height: 1.0,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle title(double size, {Color? color}) => TextStyle(
        fontFamily: display,
        fontWeight: FontWeight.w800,
        fontSize: size,
        height: 1.05,
        color: color,
      );
}

class AppSpacing {
  AppSpacing._();
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Screen edge to the edge of cards and buttons.
  static const double gutter = lg;

  /// Card edge to the text inside it. Headings outside cards are indented by
  /// this much too, so all text shares one left edge (rounded corners would
  /// otherwise make headings look like they hang left of the cards).
  static const double cardInset = lg;
}

/// Builds the Material [ThemeData] from a palette. Material widgets (inputs,
/// dialogs, snackbars, switches) pick up glass-friendly defaults from here.
ThemeData buildAppTheme(
  AppPalette p, {
  BackdropStyle backdrop = BackdropStyle.plateStamp,
}) {
  final scheme = ColorScheme.dark(
    primary: p.primary,
    onPrimary: p.onPrimary,
    secondary: p.accent,
    onSecondary: Colors.black,
    surface: p.base,
    onSurface: p.textPrimary,
    error: p.danger,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: AppType.body,
  );

  final text = base.textTheme.apply(
    bodyColor: p.textPrimary,
    displayColor: p.textPrimary,
  );

  OutlineInputBorder border(Color c) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        borderSide: BorderSide(color: c),
      );

  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        // Android 14+: the page follows the predictive-back gesture.
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        // iOS: slide with edge swipe-back.
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    canvasColor: p.base,
    textTheme: text.copyWith(
      headlineLarge: AppType.title(44, color: p.textPrimary),
      headlineMedium: AppType.title(38, color: p.textPrimary),
      headlineSmall: AppType.title(30, color: p.textPrimary),
      titleLarge: AppType.title(26, color: p.textPrimary),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 17, height: 1.4),
      // Material's default text style: primary, so names and values read
      // white. Secondary copy asks for it with `context.secondaryText`.
      bodyMedium: text.bodyMedium?.copyWith(color: p.textPrimary),
      bodySmall: text.bodySmall?.copyWith(color: p.textTertiary),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: p.textPrimary,
      centerTitle: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.glassFill,
      labelStyle: TextStyle(color: p.textSecondary),
      hintStyle: TextStyle(color: p.textTertiary),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: border(p.controlBorder),
      enabledBorder: border(p.controlBorder),
      focusedBorder: border(p.accent),
      errorBorder: border(p.dangerText),
      focusedErrorBorder: border(p.dangerText),
      errorStyle: TextStyle(color: p.dangerText),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Color.alphaBlend(p.glassFillStrong, p.base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: p.glassBorder),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color.alphaBlend(p.glassFillStrong, p.base),
      contentTextStyle: TextStyle(color: p.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accentText),
    ),
    dividerTheme: DividerThemeData(color: p.glassBorder, thickness: 1),
    iconTheme: IconThemeData(color: p.textPrimary),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    extensions: [p, AppBackdrop(backdrop)],
  );
}
