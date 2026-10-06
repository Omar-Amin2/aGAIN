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
    required this.controlBorder,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.accentText,
    required this.successText,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.dangerText,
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

  /// Decorative edge of glass panels. It doesn't identify anything, so it
  /// stays faint; controls use [controlBorder].
  final Color glassBorder;

  /// Outline of chips, steppers, fields and other controls: at least 3:1
  /// against every glass fill, so the control's edge is visible.
  final Color controlBorder;

  /// Solid fill for primary actions, and the text/icon color on top of it.
  /// The pair keeps at least 4.5:1, so a CTA may be a little darker than the
  /// plate it echoes ([PlateColors] stay true for plates, tags and charts).
  final Color primary;
  final Color onPrimary;

  /// Progress, timers and selection: fills, rings, icons and large numerals.
  final Color accent;

  /// [accent] for small text, such as dialog actions and "See all": at least
  /// 4.5:1 on every fill. Garage's green accent is too dark for that.
  final Color accentText;

  /// [success] for small text, such as a met target ("3/3") on its green
  /// tint. The plate green itself is about 3:1 there.
  final Color successText;

  /// Text, from most to least prominent. All three keep at least 4.5:1 on
  /// the base and on glass fills (`test/theme/contrast_test.dart`).
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  /// Icons of disabled controls. Exempt from contrast rules, and dimmer than
  /// [textTertiary] so a disabled control reads as off.
  final Color textDisabled;

  /// Destructive or error text, icons and outlines (Delete, Discard, form
  /// errors). [danger] is too dark for text on glass.
  final Color dangerText;

  Color get success => PlateColors.green;

  /// Destructive fills, such as the swipe-to-delete background.
  Color get danger => PlateColors.red;

  /// The solid surface a workout's exercise cards, and so their set
  /// tables, sit on: [glassFill] over [base], without the blur (only chrome
  /// is frosted).
  Color get cardSurface => Color.alphaBlend(glassFill, base);

  /// The other shade of a set table's zebra stripes: every second pending
  /// row, one step lighter than [cardSurface] in this palette's own tint.
  /// Opaque, so the text contrast on it is fixed.
  Color get rowAlt =>
      Color.alphaBlend(glassFill.withValues(alpha: glassFill.a / 2), cardSurface);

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
      controlBorder: l(controlBorder, other.controlBorder),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      accent: l(accent, other.accent),
      accentText: l(accentText, other.accentText),
      successText: l(successText, other.successText),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textTertiary: l(textTertiary, other.textTertiary),
      textDisabled: l(textDisabled, other.textDisabled),
      dangerText: l(dangerText, other.dangerText),
    );
  }
}

/// Built-in presets. "Competition" is the default identity.
class AppPalettes {
  AppPalettes._();

  static const _text = Color(0xFFF2F1EC);
  static const _textSecondary = Color.fromRGBO(242, 241, 236, 0.76);
  static const _textTertiary = Color.fromRGBO(242, 241, 236, 0.62);
  static const _textDisabled = Color.fromRGBO(242, 241, 236, 0.38);
  static const _controlBorder = Color.fromRGBO(255, 255, 255, 0.40);

  /// Light enough for 4.5:1 on strong glass (dialogs), where #FF7A7C is 4.1.
  static const _dangerText = Color(0xFFFF8A8C);

  /// CTA red: [PlateColors.red] darkened until white text on it is 5:1.
  static const _ctaRed = Color(0xFFCC3338);

  /// [PlateColors.green] lightened until it reads as text: 4.8:1 on its own
  /// 20% tint over a card, and more on every plain fill.
  static const _greenText = Color(0xFF5BC98A);

  static const competition = AppPalette(
    id: 'competition',
    name: 'Competition',
    base: Color(0xFF1E2124),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.07),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.14),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.14),
    controlBorder: _controlBorder,
    primary: _ctaRed,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: PlateColors.yellow,
    successText: _greenText,
    textPrimary: _text,
    textSecondary: _textSecondary,
    textTertiary: _textTertiary,
    textDisabled: _textDisabled,
    dangerText: _dangerText,
  );

  static const bluePlate = AppPalette(
    id: 'blue',
    name: 'Blue plate',
    base: Color(0xFF1A1E25),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.07),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.14),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.14),
    controlBorder: _controlBorder,
    primary: PlateColors.blue,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: PlateColors.yellow,
    successText: _greenText,
    textPrimary: _text,
    textSecondary: _textSecondary,
    textTertiary: _textTertiary,
    textDisabled: _textDisabled,
    dangerText: _dangerText,
  );

  static const garage = AppPalette(
    id: 'garage',
    name: 'Garage',
    base: Color(0xFF252220),
    texture: Color.fromRGBO(255, 244, 225, 0.09),
    glassFill: Color.fromRGBO(255, 248, 235, 0.07),
    glassFillStrong: Color.fromRGBO(255, 248, 235, 0.14),
    glassBorder: Color.fromRGBO(255, 248, 235, 0.14),
    controlBorder: _controlBorder,
    primary: PlateColors.yellow,
    onPrimary: Color(0xFF1E2124),
    accent: PlateColors.green,
    accentText: _greenText,
    successText: _greenText,
    textPrimary: _text,
    textSecondary: _textSecondary,
    textTertiary: _textTertiary,
    textDisabled: _textDisabled,
    dangerText: _dangerText,
  );

  static const all = [competition, bluePlate, garage];

  static AppPalette byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => competition);
}

extension PaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalettes.competition;

  /// Body text in [AppPalette.textSecondary], for subtitles and helper copy.
  /// Plain body text (`bodyMedium`, Material's default) is primary.
  TextStyle get secondaryText => Theme.of(this)
      .textTheme
      .bodyMedium!
      .copyWith(color: palette.textSecondary);
}
