// The line that says notifications are off (coach-3 T5): nothing until the OS
// has answered, nothing unless it said denied, and Turn on goes to the phone's
// notification settings.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/rest_alert_service.dart' show RestAlerts;
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/push_off_line.dart';

import '../support/fonts.dart';
import '../support/harness.dart' show FakeRestAlerts;

const _text = "Notifications are off for AGAIN, so you won't hear when your coach sends you something.";

void main() {
  setUpAll(loadAppFonts);
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  late FakePushMessaging push;
  late FakeRestAlerts alerts;

  setUp(() {
    push = FakePushMessaging();
    alerts = FakeRestAlerts();
  });

  Future<void> pump(WidgetTester tester, {PushMessaging? messaging, String text = _text}) =>
      tester.pumpWidget(MultiProvider(
        providers: [
          Provider<PushMessaging?>.value(value: messaging ?? push),
          Provider<RestAlerts>.value(value: alerts),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          home: Scaffold(body: SingleChildScrollView(child: PushOffLine(text: text))),
        ),
      ));

  testWidgets('hidden when granted', (tester) async {
    push.state = PushPermission.granted;
    await pump(tester);
    await tester.pump();
    expect(find.text(_text), findsNothing);
    expect(find.text('Turn on'), findsNothing);
  });

  testWidgets('hidden when not asked yet', (tester) async {
    push.state = PushPermission.notAsked;
    await pump(tester);
    await tester.pump();
    expect(find.text(_text), findsNothing);
    expect(find.text('Turn on'), findsNothing);
  });

  testWidgets('shown with Turn on when denied; Turn on opens the phone\'s notification settings', (tester) async {
    push.state = PushPermission.denied;
    await pump(tester);
    await tester.pump();
    expect(find.text(_text), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);

    await tester.tap(find.text('Turn on'));
    await tester.pump();
    expect(alerts.settingsOpened, 1);
  });

  testWidgets('shows nothing until permission is known', (tester) async {
    push.state = PushPermission.denied;
    await pump(tester);
    expect(find.text(_text), findsNothing, reason: 'the first frame, before the read finished');
    await tester.pump();
    expect(find.text(_text), findsOneWidget);
  });

  void background() {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
    }
  }

  void resume() {
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('read again when the app comes back: on in Settings hides it, off shows it', (tester) async {
    push.state = PushPermission.denied;
    await pump(tester);
    await tester.pump();
    expect(find.text('Turn on'), findsOneWidget);

    background();
    push.state = PushPermission.granted;
    resume();
    await tester.pump();
    expect(find.text('Turn on'), findsNothing);

    background();
    push.state = PushPermission.denied;
    resume();
    await tester.pump();
    expect(find.text('Turn on'), findsOneWidget);
  });

  testWidgets('a later read that fails hides the line instead of keeping the old answer', (tester) async {
    push.state = PushPermission.denied;
    await pump(tester);
    await tester.pump();
    expect(find.text('Turn on'), findsOneWidget);

    background();
    push.permissionError = StateError('no answer');
    resume();
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      await tester.pump();
    } finally {
      debugPrint = saved;
    }
    expect(find.text('Turn on'), findsNothing);
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: the line wraps and Turn on stays reachable', (tester) async {
    L10n.apply(AppLanguage.arabic);
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    push.state = PushPermission.denied;
    await pump(tester, text: tr("Notifications are off for {0}, so you won't hear when a client accepts or finishes a workout.", ['AGAIN']));
    await tester.pump();

    final line = find.textContaining('AGAIN');
    expect(line, findsOneWidget, reason: 'AGAIN stays in Latin letters');
    expect(find.textContaining('الإشعارات'), findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(line);
    final tops = {
      for (final b in paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: paragraph.text.toPlainText().length)))
        b.top.round(),
    };
    expect(tops.length, greaterThanOrEqualTo(2), reason: 'wrapped over several lines');
    final turnOn = find.text('تفعيل');
    expect(turnOn, findsOneWidget);
    final box = tester.getRect(turnOn);
    expect(box.left, greaterThanOrEqualTo(0));
    expect(box.right, lessThanOrEqualTo(320));
    await tester.tap(turnOn);
    await tester.pump();
    expect(alerts.settingsOpened, 1);
    expect(tester.takeException(), isNull);
  });
}
