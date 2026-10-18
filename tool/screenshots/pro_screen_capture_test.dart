// Renders the Pro screen (the paywall, owner 17 Oct) to PNGs for review:
//
//   flutter test tool/screenshots/pro_screen_capture_test.dart --dart-define=SCREENSHOT_DIR=<folder>
//
// (docs/devices/pro without it). Each case is a 390 × 844 dp phone at 2x,
// first as the screen opens, then a page at a time down to the end. The
// app runs on the test harness with the bundled fonts and Material icons:
// with the demo lifter's eight weeks of workouts, or with none; free,
// offered the store's trial, or subscribed. The store is a stand-in that
// isn't the test store, so the screen shows what a store build shows.
// `flutter test` alone never runs this file.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';

import '../../test/support/fonts.dart';
import '../../test/support/harness.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR', defaultValue: 'docs/devices/pro');

/// The app's fonts with an Arabic font merged in (merge_arabic_fonts.py): a
/// phone draws Arabic in its system font, flutter_tester in boxes.
const _fontsDir = String.fromEnvironment('FONTS_DIR');

Future<void> _loadFonts() async {
  if (_fontsDir.isEmpty) return loadAppFonts();
  const families = {
    'Barlow': ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold', 'Barlow-Bold'],
    'BigShoulders': ['BigShouldersDisplay-Bold', 'BigShouldersDisplay-ExtraBold'],
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(File('$_fontsDir/$f.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  }
}

/// Material icons from the SDK, which widget tests otherwise draw as boxes.
Future<void> _loadIcons() async {
  final engine = File(Platform.resolvedExecutable).parent;
  final font = File('${engine.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
  final loader = FontLoader('MaterialIcons')..addFont(font.readAsBytes().then((b) => ByteData.sublistView(b)));
  await loader.load();
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump();
  final element = tester.binding.rootElement!;
  await tester.runAsync(() async {
    final image = await captureImage(element);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    image.dispose();
  });
}

/// A store build's store: prices from the list, nothing simulated.
class _Store extends FakeBilling {
  _Store({super.countryCode});

  @override
  bool get isTestStore => false;
}

/// One picture: [name] is the file's, then `_1`, `_2`… down the page.
class _Case {
  const _Case(
    this.name, {
    this.palette = AppPalettes.competition,
    this.mode = 'dark',
    this.arabic = false,
    this.country = 'US',
    this.data = true,
    this.trial,
    this.subscribed = false,
    this.founders = false,
    this.onSale = true,
    this.textScale = 1,
    this.size = const Size(390, 844),
  });

  final String name;
  final AppPalette palette;

  /// `dark` or `light`.
  final String mode;
  final bool arabic;

  /// Where the store's list prices are from.
  final String country;

  /// The demo lifter's eight weeks of workouts, or none.
  final bool data;

  /// The store's free days on Yearly for this customer.
  final int? trial;
  final bool subscribed;

  /// The founders window open since the 1st of this month.
  final bool founders;

  /// False: a build that doesn't sell Pro yet (early access).
  final bool onSale;
  final double textScale;
  final Size size;
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    await _loadIcons();
  });
  tearDown(() {
    L10n.reset();
    Founders.opensAt = null;
  });

  const cases = [
    _Case('01_free_data_en_light', mode: 'light'),
    _Case('02_free_data_en_dark'),
    _Case('03_free_data_ar_light', mode: 'light', arabic: true, country: 'EG', trial: 7, founders: true),
    _Case('04_free_nodata_en_dark', data: false),
    _Case('05_trial_founders_en_light', mode: 'light', trial: 7, founders: true),
    _Case('06_subscriber_en_dark', subscribed: true),
    _Case('07_trial_garage_dark', palette: AppPalettes.garage, trial: 7),
    _Case('08_text200_360_en_dark', palette: AppPalettes.bluePlate, trial: 7, textScale: 2, size: Size(360, 640)),
    _Case('09_egypt_360_en_light', mode: 'light', country: 'EG', trial: 7, founders: true, size: Size(360, 640)),
    _Case('10_early_access_en_dark', onSale: false),
    _Case('11_early_access_en_light', mode: 'light', onSale: false),
    _Case('12_lifetime_ar_dark', arabic: true, country: 'EG'),
  ];

  for (final c in cases) {
    testWidgets(c.name, (tester) async {
      final app = await pumpApp(
        tester,
        size: c.size,
        librarySeed: bundledLibrary,
        prefs: {
          'settings.theme': c.palette.id,
          'settings.themeMode': c.mode,
          if (c.arabic) SettingsController.languageKey: AppLanguage.arabic.name,
        },
        seed: c.data ? (db) => DemoSeeder(db).seedIfEmpty() : null,
      );
      tester.view.physicalSize = c.size * 2;
      tester.view.devicePixelRatio = 2;
      // The founders window open since the 1st: Lifetime's label and last day.
      if (c.founders) Founders.opensAt = DateTime(DateTime.now().year, DateTime.now().month);
      final store = _Store(countryCode: c.country)..yearlyTrialDays = c.trial;
      if (c.subscribed) store.grantSubscription(endsAt: DateTime.now().add(const Duration(days: 214)));
      if (c.name.contains('lifetime')) store.grantLifetime();
      final pro = ProController(
        billing: store,
        cache: EntitlementCache(app.prefs),
        upsell: UpsellPolicy(app.prefs),
        featuresReady: c.onSale ? null : false,
      );
      addTearDown(pro.dispose);
      tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: ProScreen.routeName),
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(c.textScale)),
          child: ChangeNotifierProvider<ProController>.value(value: pro, child: const ProScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      if (c.subscribed || c.name.contains('lifetime')) {
        await pro.refresh();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      final scrollable = find.byType(Scrollable).last;
      final position = tester.state<ScrollableState>(scrollable).position;
      for (var page = 1;; page++) {
        await _shot(tester, '${c.name}_$page');
        if (position.pixels >= position.maxScrollExtent - 1) break;
        position.jumpTo((position.pixels + c.size.height - 220).clamp(0, position.maxScrollExtent));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'page ${page + 1}');
      }
    });
  }

  // Home's one Pro row (owner, 18 Oct), past the quiet first launches.
  for (final (name, mode) in const [('20_home_row_dark', 'dark'), ('21_home_row_light', 'light')]) {
    testWidgets(name, (tester) async {
      await pumpApp(
        tester,
        size: const Size(390, 844),
        librarySeed: bundledLibrary,
        prefs: {'settings.themeMode': mode, UpsellPolicy.kLaunches: UpsellPolicy.quietLaunches + 2},
        seed: (db) => DemoSeeder(db).seedIfEmpty(),
      );
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _shot(tester, name);
    });
  }

  // Settings' Pro row (owner, 18 Oct), its border caught mid-sweep.
  for (final (name, mode) in const [('22_settings_row_dark', 'dark'), ('23_settings_row_light', 'light')]) {
    testWidgets(name, (tester) async {
      await pumpApp(tester, size: const Size(390, 844), prefs: {'settings.themeMode': mode});
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await _shot(tester, name);
      await tester.pumpAndSettle();
    });
  }
}
