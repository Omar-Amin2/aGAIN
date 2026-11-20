// Invite links in the app (coach-3 T8): a coach's https://againgym.web.app/c/CODE
// opens the accept screen once the coach switch is known.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/coach/accept_coach_screen.dart';
import 'package:workout_tracker/services/app_links.dart';
import 'package:workout_tracker/widgets/route_guard.dart';

import '../screens/coach/coach_rig.dart';

final _invite = Uri.parse('https://againgym.web.app/c/K7Q2MPX4');
const _off = "Coach invites aren't open for this account yet.";

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

Future<T> quietly<T>(Future<T> Function() body) async {
  final saved = debugPrint;
  debugPrint = (String? m, {int? wrapWidth}) {};
  try {
    return await body();
  } finally {
    debugPrint = saved;
  }
}

/// The code the accept screen on top was opened with.
String _code(WidgetTester tester) => tester.widget<AcceptCoachScreen>(find.byType(AcceptCoachScreen)).code;

void main() {
  tearDown(L10n.reset);

  testWidgets('a launch link opens the accept screen with the code', (tester) async {
    // The launch link is taken only once signed in with Coach on, so this is
    // the gate-on path, not the signed-out one.
    final links = _LateLaunch(_invite);
    final r = await CoachRig.open(tester, appLinks: links);
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsNothing);
    expect(r.gate.settled && r.gate.enabled, isTrue);
    links.launch.complete(_invite);
    await tester.pumpAndSettle();

    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(_code(tester), 'K7Q2MPX4');
  });

  testWidgets('a link while running opens it over the tabs', (tester) async {
    final links = FakeAppLinks();
    final r = await CoachRig.open(tester, appLinks: links);
    expect(find.byType(AcceptCoachScreen), findsNothing);

    links.open(_invite);
    await tester.pumpAndSettle();

    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(_code(tester), 'K7Q2MPX4');
    expect(_nav(tester).canPop(), isTrue);
    expect(r.gate.enabled, isTrue);
  });

  testWidgets('an account not on the allow-list opens the accept screen too (owner, 17 Nov)', (tester) async {
    final links = FakeAppLinks();
    final r = await CoachRig.open(tester, appLinks: links);
    r.source.allowed.clear();
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(r.gate.canCoach, isTrue, reason: 'any account can coach (20 Nov)');

    links.open(_invite);
    await tester.pumpAndSettle();

    expect(find.text(_off), findsNothing);
    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(_code(tester), 'K7Q2MPX4');
  });

  testWidgets("signed out: the guard's Sign in", (tester) async {
    final links = FakeAppLinks();
    await CoachRig.open(tester, appLinks: links, signedInWithBackup: false);
    await tester.pumpAndSettle();

    links.open(_invite);
    await tester.pumpAndSettle();

    expect(find.byType(RouteGuard), findsOneWidget);
    expect(find.text('Sign in to continue.'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byType(AcceptCoachScreen), findsNothing);
  });

  testWidgets('gate off: "$_off"', (tester) async {
    final links = FakeAppLinks();
    final r = await CoachRig.open(tester, appLinks: links);
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(r.gate.settled, isTrue);
    expect(r.gate.enabled, isFalse);

    links.open(_invite);
    await tester.pumpAndSettle();

    expect(find.text(_off), findsOneWidget);
    expect(_nav(tester).canPop(), isFalse);
    expect(find.byType(AcceptCoachScreen), findsNothing);
  });

  testWidgets('https://example.com/c/ABCD2345 is ignored', (tester) async {
    final links = FakeAppLinks(initial: Uri.parse('https://example.com/c/ABCD2345'));
    await CoachRig.open(tester, appLinks: links);
    await tester.pumpAndSettle();
    links
      ..open(Uri.parse('https://example.com/c/ABCD2345'))
      ..open(Uri.parse('https://againgym.web.app/privacy'));
    await tester.pumpAndSettle();

    expect(links.takes, 1);
    expect(_nav(tester).canPop(), isFalse);
    expect(find.text(_off), findsNothing);
  });

  testWidgets('a link waits for the coach switch, then opens; a newer one replaces it', (tester) async {
    final links = FakeAppLinks();
    final r = await CoachRig.open(tester, appLinks: links, signedInWithBackup: false);
    r.source.fails = true;
    r.app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
    r.app.auth.signInAs('mona@example.com');
    await quietly(() async {
      await tester.pumpAndSettle();
      await r.app.account.recordConsent(bodyData: false);
      await tester.pumpAndSettle();
      expect(r.gate.settled, isFalse);

      links
        ..open(Uri.parse('https://againgym.web.app/c/AAAA2222'))
        ..open(_invite);
      await tester.pump(const Duration(minutes: 1));
      expect(find.byType(AcceptCoachScreen), findsNothing, reason: 'never routed on a guess');
    });

    r.source
      ..fails = false
      ..allowed.add(r.app.account.user!.uid);
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(_code(tester), 'K7Q2MPX4');
  });

  testWidgets('is read once: a language switch or an AppGate built again does not replay it', (tester) async {
    final links = FakeAppLinks(initial: _invite);
    final r = await CoachRig.open(tester, appLinks: links);
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsOneWidget);

    _nav(tester).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsNothing);

    await r.app.settings.setLanguage(AppLanguage.arabic);
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsNothing, reason: 'a language switch');

    // The first route built again, as a rebuild of the gate would.
    unawaited(_nav(tester).pushReplacementNamed<void, void>(AppRoutes.home));
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsNothing, reason: 'a new AppGate');
    expect(links.takes, 1);
  });
}

/// A launch link that is taken when the test says.
class _LateLaunch extends FakeAppLinks {
  _LateLaunch(Uri uri) : super(initial: uri);

  final launch = Completer<Uri?>();

  @override
  Future<Uri?> takeInitial() => launch.future;
}
