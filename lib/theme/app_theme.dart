import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_palette.dart';
import '../widgets/adaptive.dart';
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
  /// this much too, so all text shares one start edge, the left or (Arabic)
  /// the right (rounded corners would otherwise make headings look like they
  /// hang outside the cards). Insets are by start and end for that reason.
  static const double cardInset = lg;
}

/// System bar icons that read on the palette's base, with both bars
/// transparent: the app draws edge to edge behind them on Android.
SystemUiOverlayStyle appOverlayStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    // iOS names the bar's background; Android names the icons.
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}

/// The plate's "lower lip" under every [ElevatedButton]: a 3 px darker
/// bottom edge, like the rim of a rubber plate. It is translucent black, so
/// it darkens whatever fill the button has, and it insets the label by its
/// own height as the old `Container` border did.
Widget _plateLip(BuildContext context, Set<WidgetState> states, Widget? child) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: const Border(bottom: BorderSide(color: Color(0x40000000), width: 3)),
      ),
      child: Padding(padding: const EdgeInsets.only(bottom: 3), child: child),
    );

/// Builds the Material [ThemeData] from a palette. Material widgets pick up
/// the glass and plate look from the component themes here, so a plain
/// `Card`, `ElevatedButton`, `OutlinedButton`, `SegmentedButton` or chip is
/// on-brand without extra styling (`GlassPanel`, `PrimaryButton` and the
/// other glass widgets are built on them).
ThemeData buildAppTheme(
  AppPalette p, {
  BackdropStyle backdrop = BackdropStyle.plateStamp,
}) {
  final dark = p.brightness == Brightness.dark;
  final makeScheme = dark ? ColorScheme.dark : ColorScheme.light;
  final card = Color.alphaBlend(p.glassFill, p.base);
  final strong = Color.alphaBlend(p.glassFillStrong, p.base);
  final scheme = makeScheme(
    primary: p.primary,
    onPrimary: p.onPrimary,
    secondary: p.accent,
    onSecondary: Colors.black,
    // Tonal fills (FilledButton.tonal, selected segments and chips): the
    // highlighted glass, not a second brand colour.
    secondaryContainer: strong,
    onSecondaryContainer: p.textPrimary,
    surface: p.base,
    onSurface: p.textPrimary,
    error: p.danger,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: p.brightness,
    colorScheme: scheme,
    fontFamily: AppType.body,
  );

  final text = base.textTheme.apply(
    bodyColor: p.textPrimary,
    displayColor: p.textPrimary,
  );
  // Material's default text style. Button and chip labels are set in it,
  // as the hand-built glass widgets' labels were. Unlike the text theme,
  // component themes aren't merged with the type geometry (sizes, letter
  // spacing, line height) when the theme is read, so they carry it.
  final bodyMedium = text.bodyMedium!.copyWith(color: p.textPrimary);
  final body = base.typography.englishLike.bodyMedium!.merge(bodyMedium);

  OutlineInputBorder border(Color c) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        borderSide: BorderSide(color: c),
      );

  final mdShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md));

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
      bodyMedium: bodyMedium,
      bodySmall: text.bodySmall?.copyWith(color: p.textTertiary),
    ),
    // Pushed screens (Settings on Android, Library, the builder): a
    // transparent bar over the backdrop with the display face for its
    // title. Once the list scrolls, it takes the card fill so the title
    // stays legible.
    appBarTheme: AppBarThemeData(
      backgroundColor: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.scrolledUnder) ? card : Colors.transparent),
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.textPrimary,
      centerTitle: false,
      titleTextStyle: AppType.title(26, color: p.textPrimary),
      // The bar is transparent, so Material can't work out the icons from
      // its colour.
      systemOverlayStyle: appOverlayStyle(p.brightness),
    ),
    // Back arrows follow the platform: ‹ on iOS, ← on Android.
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => Icon(AppIcons.back),
    ),
    // GlassPanel's surface. A plain Card gets the fill and edge without the
    // blur.
    cardTheme: CardThemeData(
      color: p.glassFill,
      elevation: 0,
      margin: EdgeInsets.zero,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: p.glassBorder),
      ),
    ),
    // PrimaryButton: the solid plate-coloured CTA with its lower lip.
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: p.onPrimary,
        disabledBackgroundColor: p.primary.withValues(alpha: 0.5),
        disabledForegroundColor: p.onPrimary.withValues(alpha: 0.5),
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        textStyle: body.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
        iconSize: 20,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        minimumSize: const Size(64, 54),
        shape: mdShape,
        backgroundBuilder: _plateLip,
      ),
    ),
    // Colours come from the scheme: primary, or the highlighted glass for
    // FilledButton.tonal.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        textStyle: body.copyWith(fontWeight: FontWeight.w700),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        minimumSize: const Size(64, 48),
        shape: mdShape,
      ),
    ),
    // GlassButton: the secondary action on glass.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: p.glassFill,
        foregroundColor: p.textPrimary,
        disabledForegroundColor: p.textDisabled,
        side: BorderSide(color: p.glassBorder),
        textStyle: body.copyWith(fontWeight: FontWeight.w600),
        iconSize: 18,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        minimumSize: const Size(64, 48),
        shape: mdShape,
      ),
    ),
    // A plain SegmentedButton: one glass track, the chosen segment in
    // highlighted glass. GlassSegmented draws its own inset pill instead.
    segmentedButtonTheme: SegmentedButtonThemeData(
      selectedIcon: const Icon(Icons.check_rounded),
      style: SegmentedButton.styleFrom(
        backgroundColor: p.glassFill,
        selectedBackgroundColor: p.glassFillStrong,
        foregroundColor: p.textSecondary,
        selectedForegroundColor: p.textPrimary,
        disabledForegroundColor: p.textDisabled,
        side: BorderSide(color: p.glassBorder),
        textStyle: body.copyWith(fontWeight: FontWeight.w600),
        shape: mdShape,
      ),
    ),
    // GlassChip: pills with the control outline, accent-edged when chosen.
    chipTheme: ChipThemeData(
      backgroundColor: p.glassFill,
      selectedColor: p.glassFillStrong,
      disabledColor: p.glassFill,
      elevation: 0,
      pressElevation: 0,
      shadowColor: Colors.transparent,
      selectedShadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      showCheckmark: false,
      shape: const StadiumBorder(),
      side: WidgetStateBorderSide.resolveWith((s) => BorderSide(
          color: s.contains(WidgetState.selected)
              ? p.selectionEdge.withValues(alpha: dark ? 0.7 : 1)
              : p.controlBorder)),
      labelStyle: body.copyWith(
        fontWeight: FontWeight.w500,
        color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.textPrimary : p.textSecondary),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      labelPadding: EdgeInsets.zero,
      iconTheme: IconThemeData(color: p.textSecondary, size: 18),
      brightness: p.brightness,
    ),
    // The library's search: a glass field with the inputs' outline, which
    // takes the selection edge while typing.
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(p.glassFill),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: WidgetStatePropertyAll(p.glassFill),
      side: WidgetStateBorderSide.resolveWith((s) => BorderSide(
          color: s.contains(WidgetState.focused) ? p.selectionEdge : p.controlBorder)),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md))),
      textStyle: WidgetStatePropertyAll(body.copyWith(fontSize: 16, color: p.textPrimary)),
      hintStyle: WidgetStatePropertyAll(body.copyWith(fontSize: 16, color: p.textTertiary)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
      constraints: const BoxConstraints(minHeight: 52),
    ),
    // Picked rows (library pick mode): the selection edge as the fill,
    // with a check that reads on it.
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.selectionEdge : Colors.transparent),
      checkColor: WidgetStatePropertyAll(dark ? p.base : Colors.white),
      side: WidgetStateBorderSide.resolveWith((s) => s.contains(WidgetState.selected)
          ? BorderSide(color: p.selectionEdge, width: 2)
          : BorderSide(color: p.controlBorder, width: 2)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    // Radio sheets (sort, filters, Up next): the selection edge, as the
    // checkboxes, rather than a second CTA red.
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.selectionEdge : p.textSecondary),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.success : p.glassFillStrong),
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Colors.white : p.textSecondary),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Colors.transparent : p.controlBorder),
    ),
    // Collapsible sections (an exercise's how-to): no rules above and
    // below, which would double the panel's edge.
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: p.textSecondary,
      collapsedIconColor: p.textSecondary,
      textColor: p.textPrimary,
      collapsedTextColor: p.textPrimary,
      tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset),
      childrenPadding: const EdgeInsets.fromLTRB(
          AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.sm),
    ),
    // Same shape as PrimaryButton, so a FAB reads as the screen's CTA.
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.primary,
      foregroundColor: p.onPrimary,
      elevation: 2,
      highlightElevation: 4,
      shape: mdShape,
      extendedTextStyle: body.copyWith(fontWeight: FontWeight.w700),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: strong,
      surfaceTintColor: Colors.transparent,
      scrimColor: Colors.black54,
    ),
    // Drawer and sheet rows: icons in secondary text, as on Settings' rows.
    listTileTheme: ListTileThemeData(
      iconColor: p.textSecondary,
      subtitleTextStyle: body.copyWith(fontSize: 13, color: p.textSecondary),
    ),
    // GlassNavRail: the rail is transparent inside its glass capsule, the
    // selection a pill of highlighted glass, as on the phone bar.
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
      labelType: NavigationRailLabelType.all,
      groupAlignment: -1,
      minWidth: 80,
      useIndicator: true,
      indicatorColor: p.glassFillStrong,
      indicatorShape: StadiumBorder(side: BorderSide(color: p.glassBorder)),
      // The icon takes the preset's colour; labels stay readable text.
      selectedIconTheme: IconThemeData(color: p.primary, size: 24),
      unselectedIconTheme: IconThemeData(color: p.textSecondary, size: 24),
      selectedLabelTextStyle:
          body.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
      unselectedLabelTextStyle:
          body.copyWith(fontSize: 12, fontWeight: FontWeight.w500, color: p.textSecondary),
    ),
    // Routines | Exercises (and Trends' tabs): the chosen tab in primary
    // text over an accent bar.
    tabBarTheme: TabBarThemeData(
      labelColor: p.textPrimary,
      unselectedLabelColor: p.textSecondary,
      labelStyle: body.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
      unselectedLabelStyle: body.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: p.selectionEdge, width: 3),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
      ),
      dividerColor: p.glassBorder,
      overlayColor: WidgetStatePropertyAll(p.glassFill),
    ),
    // A dot on a tab (History while a workout is unfinished).
    badgeTheme: BadgeThemeData(backgroundColor: p.selectionEdge, smallSize: 8),
    // Value pickers (the weekly goal): the selection edge on a glass track,
    // as the checkboxes and radios. iOS draws a CupertinoSlider in the
    // Cupertino primary (`accentText`) instead.
    sliderTheme: SliderThemeData(
      activeTrackColor: p.selectionEdge,
      inactiveTrackColor: p.controlBorder.withValues(alpha: 0.35),
      thumbColor: p.selectionEdge,
      overlayColor: p.selectionEdge.withValues(alpha: 0.14),
      activeTickMarkColor: dark ? p.base : Colors.white,
      inactiveTickMarkColor: p.controlBorder,
      valueIndicatorColor: strong,
      valueIndicatorTextStyle: body.copyWith(fontWeight: FontWeight.w700),
    ),
    // The goal's exercise picker and the Lifts picker: the inputs' field,
    // with its menu on highlighted glass.
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: body.copyWith(fontSize: 16),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(strong),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          side: BorderSide(color: p.glassBorder),
        )),
      ),
    ),
    // ⋯ menus (routine and goal cards).
    popupMenuTheme: PopupMenuThemeData(
      color: strong,
      surfaceTintColor: Colors.transparent,
      textStyle: body,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
    ),
    // "Change date" and the photo batch's date: a dialog on highlighted
    // glass. Days keep the scheme's primary for the chosen one; today is
    // ringed with the selection edge so it can't be mistaken for it.
    datePickerTheme: DatePickerThemeData(
      backgroundColor: strong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: p.glassBorder),
      ),
      headerForegroundColor: p.textPrimary,
      headerHelpStyle: body.copyWith(fontSize: 13, color: p.textSecondary),
      dividerColor: p.glassBorder,
      todayBorder: BorderSide(color: p.selectionEdge),
      todayForegroundColor: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.onPrimary : p.textPrimary),
      cancelButtonStyle: TextButton.styleFrom(foregroundColor: p.textSecondary),
      confirmButtonStyle: TextButton.styleFrom(
          foregroundColor: p.accentText, textStyle: body.copyWith(fontWeight: FontWeight.w700)),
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
      focusedBorder: border(p.selectionEdge),
      errorBorder: border(p.dangerText),
      focusedErrorBorder: border(p.dangerText),
      errorStyle: TextStyle(color: p.dangerText),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: strong,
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
      backgroundColor: strong,
      contentTextStyle: TextStyle(color: p.textPrimary),
      // Undo (UX round 1) on the snackbar's own fill: Material's default,
      // inversePrimary, is meant for a dark snackbar and all but vanished
      // on Chalk's light one.
      actionTextColor: p.accentText,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accentText),
    ),
    // CupertinoButton and CupertinoDialogAction (AdaptiveTextButton on iOS)
    // read their colour here: the same accent text as TextButton.
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: p.brightness,
      primaryColor: p.accentText,
    ),
    dividerTheme: DividerThemeData(color: p.glassBorder, thickness: 1),
    iconTheme: IconThemeData(color: p.textPrimary),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    extensions: [p, AppBackdrop(backdrop)],
  );
}
