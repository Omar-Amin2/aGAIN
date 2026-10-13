// Pro's extra looks (ProFeature.themes): Green plate and Black iron show in
// Settings once Pro is on sale; with Pro they apply, without it a tap opens
// Pro; and when Pro ends the app shows Competition while the choice is kept.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/theme/app_palette.dart';

import '../support/harness.dart';

/// Settings › Appearance.
Future<void> _openSettings(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.settings);
  await tester.pumpAndSettle();
  await tester.tap(find.text(SettingsGroup.appearance.title));
  await tester.pumpAndSettle();
}

Future<void> _tapLook(WidgetTester tester, String name) async {
  final swatch = find.text(name);
  await tester.scrollUntilVisible(swatch, 200, scrollable: find.byType(Scrollable).first);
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
    expect(AppPalettes.forPro('garage', hasPro: false), 'garage');
    expect(AppPalettes.byId('iron'), same(AppPalettes.blackIron));
    expect(AppPalettes.resolve('iron', Brightness.light), same(AppPalettes.blackIronChalk));
  });

  testWidgets('before Pro is on sale, Settings shows no Pro looks', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);
    expect(find.text('Pro looks', skipOffstage: false), findsNothing);
    expect(find.text('Green plate', skipOffstage: false), findsNothing);
  });

  testWidgets('on sale, a free lifter\'s tap on a Pro look opens Pro and changes nothing',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await _openSettings(tester);
    await _tapLook(tester, 'Green plate');
    expect(find.byType(ProScreen), findsOneWidget);
    expect(app.settings.palette.id, 'competition');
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
}
