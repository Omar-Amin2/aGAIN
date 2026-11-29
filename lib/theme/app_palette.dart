import 'package:flutter/material.dart';

import '../models/exercise.dart';

/// Competition bumper-plate colors (IWF code), tuned for a dark UI.
/// They carry meaning across the app: plates on the bar, muscle-group tags,
/// chart series. Shared by every preset; on the light palettes, tags and
/// charts ask [AppPalette.muscle], which swaps the white plate for steel.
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
    required this.brightness,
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

  /// Dark presets are the brand and the default; each has a light "Chalk"
  /// variant with the same id ([AppPalettes.resolve]).
  final Brightness brightness;

  /// Graphite base behind everything (chalk-white on the light palettes).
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

  /// Outline that marks what is selected or focused (a chosen chip or
  /// swatch, the focused field): the accent, or its text shade on chalk,
  /// where the yellow is 1.6:1.
  Color get selectionEdge => brightness == Brightness.dark ? accent : accentText;

  /// The faint light along the top of a glass panel, its depth (no shadow
  /// under it). On chalk the fill is near white already, so it is brighter.
  Color get sheen =>
      brightness == Brightness.dark ? const Color(0x12FFFFFF) : const Color(0x99FFFFFF);

  /// The halo around what floats over the page (the tab bar and rail, the
  /// workout bar), close to it rather than a box under it. On chalk the
  /// dark palettes' black would read as a grey slab, so it is fainter there.
  Color get barShadow =>
      brightness == Brightness.dark ? const Color(0x59000000) : const Color(0x1F000000);

  /// [barShadow] as the floating bars draw it: all around, hugging the edge.
  List<BoxShadow> get floatShadow => [
        BoxShadow(color: barShadow, blurRadius: 14, offset: const Offset(0, 3), blurStyle: BlurStyle.outer),
      ];

  /// A muscle group's plate color for tags, chart bars and thumbnail rims.
  /// The white 5 kg plate vanishes on chalk, so light palettes use steel
  /// for Arms (4.7:1 on a card).
  Color muscle(String group) {
    final c = PlateColors.forMuscle(group);
    return brightness == Brightness.light && c == PlateColors.white ? _steelOnChalk : c;
  }

  static const _steelOnChalk = Color(0xFF6B7178);

  /// The PRO tag (`ProBadge`): the 25 kg plate's red as a tint, its text a
  /// dark red on chalk and a light one on the dark palettes (owner, 18 Oct:
  /// the yellow plate read as a sticker). Opaque, so its contrast is fixed:
  /// about 6.7:1 on chalk, 7.7:1 on dark. [proTagEdge] keeps it crisp on glass.
  Color get proTagFill => brightness == Brightness.dark ? const Color(0xFF4A1E21) : const Color(0xFFFCE3E3);
  Color get proTagText => brightness == Brightness.dark ? const Color(0xFFFFA9AB) : const Color(0xFF9B1B20);
  Color get proTagEdge => PlateColors.red.withValues(alpha: brightness == Brightness.dark ? 0.55 : 0.35);

  /// The solid surface a workout's exercise cards, and so their set
  /// tables, sit on: [glassFill] over [base], without the blur (only chrome
  /// is frosted).
  Color get cardSurface => Color.alphaBlend(glassFill, base);

  /// The other shade of a set table's zebra stripes: every second pending
  /// row, one step lighter than [cardSurface] in this palette's own tint.
  /// On chalk the card is already near white, so the step goes the other
  /// way: a 4% veil of ink. Opaque, so the text contrast on it is fixed.
  Color get rowAlt => brightness == Brightness.dark
      ? Color.alphaBlend(glassFill.withValues(alpha: glassFill.a / 2), cardSurface)
      : Color.alphaBlend(textPrimary.withValues(alpha: 0.04), cardSurface);

  /// [accent] where it must read at 3:1 on a card: large numerals (the rest
  /// countdown, the effort guide) and marks of state (the current set row's
  /// bar and ✓, the summary's band). The accent itself on the dark
  /// palettes; its text shade on chalk, where the yellow is 1.6:1.
  Color get accentLarge => brightness == Brightness.dark ? accent : accentText;

  /// The SET column's warm-up "W": the 15 kg plate's yellow, or its text
  /// shade on chalk ([AppPalettes._goldText]).
  Color get warmupText =>
      brightness == Brightness.dark ? PlateColors.yellow : AppPalettes._goldText;

  /// The SET column's drop set "D": the 20 kg plate's blue, lightened on the
  /// dark palettes and darkened on chalk until it reads at 4.5:1 on every
  /// row shade (the plate blue itself is about 3:1 on dark, 3.9:1 on a
  /// done chalk row).
  Color get dropText =>
      brightness == Brightness.dark ? AppPalettes._dropTextDark : AppPalettes._dropTextChalk;

  /// Personal records: H3's medal, the PR toast and the summary's records.
  /// Gold, as the yellow plate; its text shade on chalk.
  Color get recordText =>
      brightness == Brightness.dark ? PlateColors.yellow : AppPalettes._goldText;

  /// "Look at this" text and its icon, short of an error: the import's
  /// "Check" status and its assisted-weight note. The plate yellow on the
  /// dark palettes (whatever their accent), its text shade on chalk, where
  /// the yellow is 1.6:1.
  Color get warningText =>
      brightness == Brightness.dark ? PlateColors.yellow : AppPalettes._goldText;

  /// The colour of a workout's or a routine's [index]-th superset (A, B,
  /// C…, `SupersetTag.index`): its pill, the 3 dp rail on its cards and its
  /// line in the superset sheet (hevy-reference §2.11, H10). Never alone:
  /// the group's letter always goes with it (§7.5). Light shades on the dark
  /// palettes, dark ones on chalk, each at least 3:1 on every surface as a
  /// rail and 4.5:1 under its pill's text ([onSuperset];
  /// `test/theme/contrast_test.dart`). Six, then round again: the letter
  /// tells two groups of one colour apart.
  Color supersetColor(int index) {
    final shades = brightness == Brightness.dark ? AppPalettes._supersetDark : AppPalettes._supersetChalk;
    return shades[index % shades.length];
  }

  /// A superset pill's text on its [supersetColor]: ink on the dark
  /// palettes' light shades, white on chalk's dark ones.
  Color get onSuperset => brightness == Brightness.dark ? AppPalettes._ink : Colors.white;

  /// Text on a solid [accent] fill (a toggle that is on): ink, as the
  /// plates' yellow and green are light in every palette.
  Color get onAccent => AppPalettes._ink;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(AppPalette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      id: t < 0.5 ? id : other.id,
      name: t < 0.5 ? name : other.name,
      brightness: t < 0.5 ? brightness : other.brightness,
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
    brightness: Brightness.dark,
    base: Color(0xFF16171A),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.09),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.17),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.26),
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
    brightness: Brightness.dark,
    base: Color(0xFF1A1E25),
    texture: Color.fromRGBO(255, 255, 255, 0.09),
    glassFill: Color.fromRGBO(255, 255, 255, 0.07),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.14),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.22),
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
    brightness: Brightness.dark,
    base: Color(0xFF252220),
    texture: Color.fromRGBO(255, 244, 225, 0.09),
    glassFill: Color.fromRGBO(255, 248, 235, 0.07),
    glassFillStrong: Color.fromRGBO(255, 248, 235, 0.14),
    glassBorder: Color.fromRGBO(255, 248, 235, 0.22),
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

  /// The first row in Settings. Only Competition is free (owner, 14 Oct);
  /// Blue plate and Garage launched free and join Pro when it goes on sale
  /// ([earlyAccess], `EarlyAccess` in `config/pro_features.dart`).
  static const all = [competition, bluePlate, garage];

  /// The looks that launched free and are Pro once sales open.
  static const earlyAccess = [bluePlate, garage];

  /// Pro's extra looks (ProFeature.themes): a 10 kg green plate, and black
  /// iron with a white plate. Shown once Pro is on sale; without Pro the app
  /// keeps the lifter's choice and shows Competition ([forPro]).
  static const greenPlate = AppPalette(
    id: 'green',
    name: 'Green plate',
    brightness: Brightness.dark,
    base: Color(0xFF18201B),
    texture: Color.fromRGBO(235, 255, 242, 0.09),
    glassFill: Color.fromRGBO(235, 255, 242, 0.07),
    glassFillStrong: Color.fromRGBO(235, 255, 242, 0.14),
    glassBorder: Color.fromRGBO(235, 255, 242, 0.22),
    controlBorder: _controlBorder,
    // PlateColors.green darkened until white text on it is 5:1.
    primary: Color(0xFF1F7A45),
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

  static const blackIron = AppPalette(
    id: 'iron',
    name: 'Black iron',
    brightness: Brightness.dark,
    base: Color(0xFF121315),
    texture: Color.fromRGBO(255, 255, 255, 0.08),
    glassFill: Color.fromRGBO(255, 255, 255, 0.06),
    glassFillStrong: Color.fromRGBO(255, 255, 255, 0.13),
    glassBorder: Color.fromRGBO(255, 255, 255, 0.20),
    controlBorder: _controlBorder,
    primary: PlateColors.white,
    onPrimary: Color(0xFF17191C),
    accent: PlateColors.yellow,
    accentText: PlateColors.yellow,
    successText: _greenText,
    textPrimary: _text,
    textSecondary: _textSecondary,
    textTertiary: _textTertiary,
    textDisabled: _textDisabled,
    dangerText: _dangerText,
  );

  static const pro = [greenPlate, blackIron];

  /// Whether [id] is one of Pro's looks: [pro]'s or [earlyAccess]'s.
  static bool isPro(String? id) => [...earlyAccess, ...pro].any((p) => p.id == id);

  /// The preset to show for the chosen [id]: a Pro look only with Pro, else
  /// Competition; the choice itself is kept for when Pro comes back.
  static String forPro(String id, {required bool hasPro}) => isPro(id) && !hasPro ? competition.id : id;

  static AppPalette byId(String? id) =>
      [...all, ...pro].firstWhere((p) => p.id == id, orElse: () => competition);

  // Chalk: the light palette (`ux.md` §3). Every preset keeps its plate
  // colors; surfaces and text are shared. Ratios are checked by
  // `test/theme/contrast_test.dart`.
  static const _chalk = Color(0xFFECEAE4);
  static const _ink = Color(0xFF17191C);
  static const _inkSecondary = Color.fromRGBO(23, 25, 28, 0.72);
  static const _inkTertiary = Color.fromRGBO(23, 25, 28, 0.64);
  static const _inkDisabled = Color.fromRGBO(23, 25, 28, 0.38);
  static const _chalkTexture = Color.fromRGBO(0, 0, 0, 0.06);
  static const _chalkFill = Color.fromRGBO(255, 255, 255, 0.72);
  static const _chalkFillStrong = Color.fromRGBO(255, 255, 255, 0.92);
  static const _chalkBorder = Color.fromRGBO(0, 0, 0, 0.10);
  static const _chalkControlBorder = Color.fromRGBO(0, 0, 0, 0.48);

  /// The 15 kg yellow is a fill on chalk (1.6:1 as text); this is its text.
  static const _goldText = Color(0xFF7A5C00);

  /// Superset colours ([AppPalette.supersetColor]): purple (Hevy's first),
  /// teal, orange, pink, blue and lime, light for the dark palettes…
  static const _supersetDark = [
    Color(0xFFC5A8FF),
    Color(0xFF5FD8CB),
    Color(0xFFFFB86B),
    Color(0xFFFF8FC4),
    Color(0xFF9CC9FF),
    Color(0xFFD7E36A),
  ];

  /// …and dark for chalk.
  static const _supersetChalk = [
    Color(0xFF6B3FC0),
    Color(0xFF00756A),
    Color(0xFF9A4A00),
    Color(0xFFB0245E),
    Color(0xFF1F5BBF),
    Color(0xFF5C6B00),
  ];

  /// [PlateColors.blue] as text: lightened for the dark palettes (5:1 on a
  /// done row's tint), darkened for chalk (5.1:1 there).
  static const _dropTextDark = Color(0xFF8AB4F8);
  static const _dropTextChalk = Color(0xFF1F5BBF);
  static const _chalkDanger = Color(0xFFB3261E);

  /// Dark enough for 4.5:1 on the met-target badge's green tint too
  /// (`ux.md`'s `#1E7F45` is 3.9:1 there and 4.2:1 on the base).
  static const _chalkGreenText = Color(0xFF1B733E);

  static const competitionChalk = AppPalette(
    id: 'competition',
    name: 'Competition',
    brightness: Brightness.light,
    base: _chalk,
    texture: _chalkTexture,
    glassFill: _chalkFill,
    glassFillStrong: _chalkFillStrong,
    glassBorder: _chalkBorder,
    controlBorder: _chalkControlBorder,
    // A shade darker than the dark palette's CTA red: 5.5:1 under white.
    primary: Color(0xFFC62D32),
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: _goldText,
    successText: _chalkGreenText,
    textPrimary: _ink,
    textSecondary: _inkSecondary,
    textTertiary: _inkTertiary,
    textDisabled: _inkDisabled,
    dangerText: _chalkDanger,
  );

  static const bluePlateChalk = AppPalette(
    id: 'blue',
    name: 'Blue plate',
    brightness: Brightness.light,
    base: _chalk,
    texture: _chalkTexture,
    glassFill: _chalkFill,
    glassFillStrong: _chalkFillStrong,
    glassBorder: _chalkBorder,
    controlBorder: _chalkControlBorder,
    primary: PlateColors.blue,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: _goldText,
    successText: _chalkGreenText,
    textPrimary: _ink,
    textSecondary: _inkSecondary,
    textTertiary: _inkTertiary,
    textDisabled: _inkDisabled,
    dangerText: _chalkDanger,
  );

  static const garageChalk = AppPalette(
    id: 'garage',
    name: 'Garage',
    brightness: Brightness.light,
    base: _chalk,
    texture: _chalkTexture,
    glassFill: _chalkFill,
    glassFillStrong: _chalkFillStrong,
    glassBorder: _chalkBorder,
    controlBorder: _chalkControlBorder,
    primary: PlateColors.yellow,
    onPrimary: Color(0xFF1E2124),
    accent: PlateColors.green,
    accentText: _chalkGreenText,
    successText: _chalkGreenText,
    textPrimary: _ink,
    textSecondary: _inkSecondary,
    textTertiary: _inkTertiary,
    textDisabled: _inkDisabled,
    dangerText: _chalkDanger,
  );

  static const chalk = [competitionChalk, bluePlateChalk, garageChalk];

  static const greenPlateChalk = AppPalette(
    id: 'green',
    name: 'Green plate',
    brightness: Brightness.light,
    base: _chalk,
    texture: _chalkTexture,
    glassFill: _chalkFill,
    glassFillStrong: _chalkFillStrong,
    glassBorder: _chalkBorder,
    controlBorder: _chalkControlBorder,
    primary: Color(0xFF1B6E3E),
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: _goldText,
    successText: _chalkGreenText,
    textPrimary: _ink,
    textSecondary: _inkSecondary,
    textTertiary: _inkTertiary,
    textDisabled: _inkDisabled,
    dangerText: _chalkDanger,
  );

  static const blackIronChalk = AppPalette(
    id: 'iron',
    name: 'Black iron',
    brightness: Brightness.light,
    base: _chalk,
    texture: _chalkTexture,
    glassFill: _chalkFill,
    glassFillStrong: _chalkFillStrong,
    glassBorder: _chalkBorder,
    controlBorder: _chalkControlBorder,
    primary: PlateColors.rubber,
    onPrimary: Colors.white,
    accent: PlateColors.yellow,
    accentText: _goldText,
    successText: _chalkGreenText,
    textPrimary: _ink,
    textSecondary: _inkSecondary,
    textTertiary: _inkTertiary,
    textDisabled: _inkDisabled,
    dangerText: _chalkDanger,
  );

  static const proChalk = [greenPlateChalk, blackIronChalk];

  /// The preset [id] (Competition when unknown) in [brightness].
  static AppPalette resolve(String? id, Brightness brightness) {
    final presets = brightness == Brightness.dark ? [...all, ...pro] : [...chalk, ...proChalk];
    return presets.firstWhere((p) => p.id == id, orElse: () => presets.first);
  }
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
