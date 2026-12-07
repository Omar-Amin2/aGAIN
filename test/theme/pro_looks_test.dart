// Pro's extra looks (ProFeature.themes): Green plate and Black iron show in
// Settings once Pro is on sale; Blue plate, Garage and three backgrounds
// launched free and join them then (owner, 14 Oct). With Pro they apply,
// without it a tap opens Pro; and when Pro ends the app shows Competition
// and Plate face while the choice is kept.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/backdrop.dart';

import '../support/harness.dart';

/// Settings › Language & appearance.
Future<void> _openSettings(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.settings);
  await tester.pumpAndSettle();
  final row = find.text(SettingsGroup.appearance.title);
  await tester.scrollUntilVisible(
    row,
    200,
    scrollable: find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> _tapLook(WidgetTester tester, String name) async {
  final swatch = find.text(name);
  await tester.scrollUntilVisible(swatch, 200, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(swatch);
  await tester.pumpAndSettle();
  await tester.tap(swatch);
  await tester.pumpAndSettle();
}

/// Taps the background [name] in the 3+2 grid under "Background".
Future<void> _tapBackdrop(WidgetTester tester, String name) async {
  final swatch = find.text(name);
  await tester.scrollUntilVisible(swatch, 200, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(swatch);
  await tester.pumpAndSettle();
  await tester.tap(swatch);
  await tester.pumpAndSettle();
}

/// The primary colour of the theme the app is drawn with now.
Color _primary(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(Scaffold).last)).extension<AppPalette>()!.primary;

void main() {
  test('a Pro look shows only with Pro; the choice is kept', () {
    expect(AppPalettes.isPro('green'), isTrue);
    expect(AppPalettes.isPro('competition'), isFalse);
    expect(AppPalettes.forPro('green', hasPro: true), 'green');
    expect(AppPalettes.forPro('green', hasPro: false), 'competition');
    expect(AppPalettes.forPro('garage', hasPro: false), 'competition');
    expect(AppPalettes.forPro('blue', hasPro: false), 'competition');
    expect(AppPalettes.forPro('competition', hasPro: false), 'competition');
    expect(AppPalettes.byId('iron'), same(AppPalettes.blackIron));
    expect(AppPalettes.resolve('iron', Brightness.light), same(AppPalettes.blackIronChalk));
  });

  test('only Plate face and Plain are free backgrounds', () {
    expect({for (final s in BackdropStyle.values) if (!s.isPro) s},
        {BackdropStyle.plateStamp, BackdropStyle.plain});
    expect(BackdropStyle.concrete.forPro(hasPro: false), BackdropStyle.plateStamp);
    expect(BackdropStyle.concrete.forPro(hasPro: true), BackdropStyle.concrete);
    expect(BackdropStyle.plain.forPro(hasPro: false), BackdropStyle.plain);
  });

  testWidgets('before Pro is on sale, Settings shows no Pro looks', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);
    expect(find.text('Pro looks', skipOffstage: false), findsNothing);
    expect(find.text('Green plate', skipOffstage: false), findsNothing);
  });

  testWidgets('before Pro is on sale, Garage and Concrete are free for now', (tester) async {
    final app = await pumpApp(tester);
    await _openSettings(tester);
    expect(find.text('Looks marked PRO are free until Pro goes on sale.', skipOffstage: false),
        findsOneWidget);
    await _tapLook(tester, 'Garage');
    await _tapBackdrop(tester, 'Concrete');
    expect(find.byType(ProScreen), findsNothing);
    expect(app.settings.palette.id, 'garage');
    expect(app.settings.backdrop, BackdropStyle.concrete);
    expect(_primary(tester), anyOf(AppPalettes.garage.primary, AppPalettes.garageChalk.primary));
  });

  testWidgets("on sale, a free lifter's tap on Garage or Concrete tries it on, saving nothing (owner, 19 Oct)",
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await _openSettings(tester);
    expect(find.text('Looks marked PRO are free until Pro goes on sale.', skipOffstage: false),
        findsNothing);
    await _tapLook(tester, 'Garage');
    expect(find.byType(ProScreen), findsNothing, reason: 'a preview first, not the paywall');
    expect(find.text('Trying on Garage', skipOffstage: false), findsOneWidget);
    expect(_primary(tester), anyOf(AppPalettes.garage.primary, AppPalettes.garageChalk.primary));
    expect(app.settings.palette.id, 'competition', reason: 'nothing saved');
    await _tapBackdrop(tester, 'Concrete');
    expect(app.settings.previewBackdrop, BackdropStyle.concrete);
    expect(app.settings.previewPalette, isNull, reason: 'one preview at a time');
    expect(app.settings.backdrop, BackdropStyle.plateStamp);
  });

  testWidgets('the try-on: Cancel puts the look back; Get Pro opens Pro; leaving ends it', (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await _openSettings(tester);
    await _tapLook(tester, 'Green plate');
    final cancel = find.widgetWithText(TextButton, 'Cancel');
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(app.settings.previewing, isFalse);
    expect(_primary(tester), anyOf(AppPalettes.competition.primary, AppPalettes.competitionChalk.primary));

    await _tapLook(tester, 'Green plate');
    final getPro = find.widgetWithText(FilledButton, 'Get Pro to keep it');
    await tester.ensureVisible(getPro);
    await tester.pumpAndSettle();
    await tester.tap(getPro);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(ProScreen))).pop();
    await tester.pumpAndSettle();
    expect(app.settings.palette.id, 'competition', reason: 'not bought, not kept');

    Navigator.of(tester.element(find.text('Trying on Green plate'))).pop();
    await tester.pumpAndSettle();
    expect(app.settings.previewing, isFalse, reason: 'leaving Appearance ends the preview');
  });

  testWidgets('on sale, a background chosen while free shows as Plate face, and is kept',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await app.settings.setBackdrop(BackdropStyle.concrete);
    await tester.pumpAndSettle();
    final shown = Theme.of(tester.element(find.byType(Scaffold).last)).extension<AppBackdrop>()!.style;
    expect(shown, BackdropStyle.plateStamp);
    expect(app.settings.backdrop, BackdropStyle.concrete, reason: 'kept for when Pro comes in');
  });

  testWidgets('with Pro the look applies; when Pro ends the app shows Competition and keeps it',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    await _openSettings(tester);
    await _tapLook(tester, 'Green plate');
    expect(app.settings.palette.id, 'green');
    expect(_primary(tester), anyOf(AppPalettes.greenPlate.primary, AppPalettes.greenPlateChalk.primary));

    app.billing.refund();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.isPro, isFalse);
    expect(app.settings.palette.id, 'green', reason: 'kept for when Pro comes back');
    expect(_primary(tester), isNot(AppPalettes.greenPlate.primary));
    expect(_primary(tester), anyOf(AppPalettes.competition.primary, AppPalettes.competitionChalk.primary));
  });

  testWidgets('Language & appearance lays out at 200% text scale without clipping or overflow',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(360, 640), proOnSale: true);
    await _openSettings(tester);
    await _tapLook(tester, 'Green plate');
    await _tapBackdrop(tester, 'Rubber floor');
    expect(find.text('Trying on Rubber floor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
