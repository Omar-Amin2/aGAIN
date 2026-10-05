import 'package:flutter/material.dart';

import '../models/exercise.dart';

/// Competition bumper-plate colors (IWF code), tuned for a dark UI.
/// They carry meaning across the app: plates on the bar, muscle-group tags,
/// chart series. Shared by every preset.
class PlateColors {
  PlateColors._();
  static const red = Color(0xFFE0393E); // 25 kg
  static const blue = Color(0xFF2F6FD6); // 20 kg
  static const yellow = Color(0xFFF2C230); // 15 kg
  static const green = Color(0xFF2EA35C); // 10 kg
  static const white = Color(0xFFECEBE6); // 5 kg
  static const steel = Color(0xFF9AA1A8); // bar, collars, change plates
  static const rubber = Color(0xFF2B2E33); // small change plates

  /// Muscle groups wear a plate color so tags and charts read consistently.
  static Color forMuscle(String group) => switch (group) {
        MuscleGroups.chest => red,
        MuscleGroups.back => blue,
        MuscleGroups.legs => yellow,
        MuscleGroups.shoulders => green,
        MuscleGroups.arms => white,
        _ => steel,
      };
}

/// Every color the UI uses, grouped as one theme object.
///
/// Screens never hard-code colors: they read `context.palette`, so switching
/// presets in Settings re-skins the whole app without touching screen code.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.id,
    required this.name,
    required this.base,
    required this.texture,
    required this.glassFill,
    required this.glassFillStrong,
    required this.glassBorder,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
  });

  final String id;
  final String name;

  /// Graphite base behind everything.
  final Color base;

  /// Fleck color of the rubber-floor texture painted over [base].
  final Color texture;

  /// Frosted glass panels: translucent fill + 1px translucent border.
  final Color glassFill;

  /// Brighter fill for highlighted glass (active nav pill, selected chips).
  final Color glassFillStrong;
  final Color glassBorder;

  /// Solid fill for primary actions, and the text/icon color on top of it.
  final Color primary;
  final Color onPrimary;

  /// Progress, timers and selection.
  final Color accent;

  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  Color get success => PlateColors.green;
  Color get danger => PlateColors.red;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(AppPalette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      id: t < 0.5 ? id : other.id,
      name: t < 0.5 ? name : other.name,
      base: l(base, other.base),
      texture: l(texture, other.texture),
      glassFill: l(glassFill, other.glassFill),
      glassFillStrong: l(glassFillStrong, other.glassFillStrong),
      glassBorder: l(glassBorder, other.glassBorder),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      accent: l(accent, other.accent),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textTertiary: l(textTertiary, other.textTertiary),
    );
  }
}

/// Built-in presets. "Competition" is the default identity.
class AppPalettes {
  AppPalettes._();

  static const _text = Color(0xFFF2F1EC);

  static const competition = AppPalette(
    id: 'competition',
    name: 'Competition',
    base: Color(0xFF1E2124),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.07),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.14),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.14),
    primary: PlateColors.red,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    textPrimary: _text,
    textSecondary: Color.fromRGBO(242, 241, 236, 0.62),
    textTertiary: Color.fromRGBO(242, 241, 236, 0.40),
  );

  static const bluePlate = AppPalette(
    id: 'blue',
    name: 'Blue plate',
    base: Color(0xFF1A1E25),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.07),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.14),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.14),
    primary: PlateColors.blue,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    textPrimary: _text,
    textSecondary: Color.fromRGBO(242, 241, 236, 0.62),
    textTertiary: Color.fromRGBO(242, 241, 236, 0.40),
  );

  static const garage = AppPalette(
    id: 'garage',
    name: 'Garage',
    base: Color(0xFF252220),
    texture: Color.fromRGBO(255, 244, 225, 0.09),
    glassFill: Color.fromRGBO(255, 248, 235, 0.07),
    glassFillStrong: Color.fromRGBO(255, 248, 235, 0.14),
    glassBorder: Color.fromRGBO(255, 248, 235, 0.14),
    primary: PlateColors.yellow,
    onPrimary: Color(0xFF1E2124),
    accent: PlateColors.green,
    textPrimary: _text,
    textSecondary: Color.fromRGBO(242, 241, 236, 0.62),
    textTertiary: Color.fromRGBO(242, 241, 236, 0.40),
  );

  static const all = [competition, bluePlate, garage];

  static AppPalette byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => competition);
}

extension PaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalettes.competition;
}
