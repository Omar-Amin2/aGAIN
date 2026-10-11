// P8 (part 4): the iOS Live Activity walked through the real app on an
// iPhone simulator, in dark and then light mode, with the real
// `LiveActivityChannel` (ActivityKit) underneath: Settings › Rest timer's
// Live Activity row; the card a workout starts with the app in front (the
// set that is next and the workout's time, between rests); a rest counting
// down, moved by the app's +15; the card's own buttons (+15, −15, Skip /
// Done, Complete set) as the platform hands them over (`tap`, through the
// engine's channel buffers, exactly as `LiveActivityChannel.deliver` sends
// it), each once; the rest over (stale); a tap on the card opening the
// minimised workout (`openLink`); the switch off (no card, on ActivityKit
// too) and on again; and the finish ending it. On Android it checks there
// is no card service at all (the countdown notification is the lock
// screen there). On an install with the demo data (Alex Demo):
//
//   flutter test integration_test/la_flow_test.dart \
//     --dart-define=DEMO_DATA=true -d <iPhone simulator>
//
// Each step prints "LA ✓ <step>" as it passes. With
// --dart-define=LA_SHOTS=true it also stops where a screenshot is worth
// taking: it prints "LA SHOT <name> <where>" and waits (up to 15 minutes,
// pumping frames) for a file of that name in the app's Documents/la_shots
// folder, which the host writes once it has taken the screenshot. <where>
// is `app` (the app as it is), `island` (the host sends the app to the
// background, e.g. `xcrun simctl launch <udid> com.apple.Preferences`, and
// screenshots the Dynamic Island) or `cover` (the same, then the lock
// screen's card, from the notification centre or the lock screen). Before
// each pass it prints "LA MODE <dark|light>" so the host can match the
// simulator's appearance (`xcrun simctl ui <udid> appearance …`).
//
// The lock screen's buttons themselves are system UI no test reaches; the
// taps are handed to the app as the platform hands them, with the payload
// the card carries (`WorkoutCard.target`). Pressing them on the simulator
// or a phone is a manual step (manual-steps.md, P8 part 4).
//
// The workouts it starts are finished (dark) and discarded (light); the
// theme, rest-permission and lock-screen preferences it touches are put
// back at the end. `flutter test` on a device uninstalls the app when the
// run ends.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

const _shots = bool.fromEnvironment('LA_SHOTS');
const _routine = 'Push Day';

late WidgetTester _t;
late Directory _acks;

/// Pumps frames for [d] of real time (a running rest never lets
/// `pumpAndSettle` finish).
Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

/// [atLeast] of frames, then more while an animation runs, for at most 5 s.
Future<void> _settle([Duration atLeast = const Duration(milliseconds: 600)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitGone(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f to go');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _until(bool Function() ok, String what, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

/// Waits (pumping) for [f] to complete.
Future<T> _await<T>(Future<T> f, String what, {Duration timeout = const Duration(seconds: 10)}) async {
  T? value;
  Object? error;
  var done = false;
  f.then((v) {
    value = v;
    done = true;
  }, onError: (Object e) {
    error = e;
    done = true;
  });
  await _until(() => done, what, timeout: timeout);
  if (error != null) throw error!;
  return value as T;
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

/// Taps [f] where it is, as a lifter would.
Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

/// Closes the route on top, as the system back gesture does.
Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('LA ▶ $name');
  await body();
  debugPrint('LA ✓ $name');
}

/// Holds the app for the host's screenshot [name] ([where]: `app`,
/// `island` or `cover`); nothing without LA_SHOTS. What the host wrote
/// in the ack.
Future<String?> _shot(String name, {String where = 'app'}) async {
  if (!_shots) return null;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('LA SHOT $name $where');
  final end = DateTime.now().add(const Duration(minutes: 15));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
  // Back in front: let the lifecycle and the card catch up.
  await _settle(const Duration(seconds: 1));
  return ack.readAsStringSync().trim();
}

BuildContext get _shell => _t.element(find.byType(MainShell));

/// Read once the shell is up: it is offstage under Settings and the sheets.
late SettingsController _settings;
late LiveActivityService _cards;
BuildContext get _session => _t.element(find.byType(SetDock));
ActiveSessionController get _c => Provider.of<ActiveSessionController>(_session, listen: false);
RestTimerController get _rest => Provider.of<RestTimerController>(_session, listen: false);

/// Every entry [c] has logged, warm-ups too.
int _entries(ActiveSessionController c) => c.exercises.fold(0, (n, e) => n + e.sets.length);

Future<void> _tab(String label) => _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

Finder _routineCard(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RoutineCard'),
);

Future<void> _openDrawer() async {
  final avatar = find.byTooltip('Open navigation menu');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(
      avatar,
      -300,
      scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first,
    );
  }
  await _tap(avatar);
  await _waitFor(find.byType(MainDrawer));
}

Future<void> _openSettings() async {
  await _openDrawer();
  await _tap(find.descendant(of: find.byType(MainDrawer), matching: find.text('Settings')));
  await _waitFor(find.byType(SettingsScreen));
}

/// Taps the dock's Log once and lets the set land.
Future<void> _log() async {
  await _t.tap(find.byType(LogSetButton));
  await _settle(const Duration(milliseconds: 900));
}

/// The cards ActivityKit has up now (any run's), as the launch's clean-up
/// reads them: the real platform, not what the app thinks it shows.
Future<List<String>> _platformCards() async {
  final list = await _await(
    MethodChannelLiveActivityGateway.channel.invokeListMethod<Object?>('running'),
    'the platform\'s cards',
  );
  return [
    for (final item in list ?? const <Object?>[])
      if (item is Map && item['session'] is String) item['session'] as String,
  ];
}

/// Waits for the card the app shows to satisfy [ok] (its wish has reached
/// the platform once [LiveActivityService.settled] completes).
Future<WorkoutCard?> _cardWhen(bool Function(WorkoutCard? card) ok, String what) async {
  await _until(() => ok(_cards.shown), what);
  await _await(_cards.settled, 'the card to reach the platform');
  return _cards.shown;
}

/// A tap on the card's button [kind] as `LiveActivityChannel.deliver`
/// hands it to Dart (`tap`, the RestAction JSON with a fresh id), through
/// the engine's channel buffers; Dart's answer: whether it took it.
var _tapIds = 0;
Future<bool> _cardButton(RestActionKind kind, RestActionTarget target, {String? id}) async {
  const codec = StandardMethodCodec();
  final tap = RestAction(
    kind: kind,
    target: target,
    at: DateTime.now(),
    id: id ?? 'la-flow-${DateTime.now().microsecondsSinceEpoch}-${++_tapIds}',
  );
  final answer = Completer<Object?>();
  ServicesBinding.instance.channelBuffers.push(
    MethodChannelLiveActivityGateway.channel.name,
    codec.encodeMethodCall(MethodCall(MethodChannelLiveActivityGateway.tapMethod, tap.toJson())),
    (reply) => answer.complete(reply == null ? null : codec.decodeEnvelope(reply)),
  );
  final taken = await _await(answer.future, 'the answer to ${kind.id}', timeout: const Duration(seconds: 5));
  await _settle(const Duration(milliseconds: 900));
  return taken == true;
}

/// A tap on the card itself as the platform hands it over (`openLink`).
Future<void> _cardLink(String sessionId) async {
  const codec = StandardMethodCodec();
  ServicesBinding.instance.channelBuffers.push(
    MethodChannelLiveActivityGateway.channel.name,
    codec.encodeMethodCall(MethodCall(MethodChannelLiveActivityGateway.openLinkMethod, sessionId)),
    (_) {},
  );
  await _settle(const Duration(seconds: 1));
}

Future<void> _pass(String mode) async {
  debugPrint('LA MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settings.setRestLockScreen(true);
  await _settle(const Duration(seconds: 1));

  await _step('$mode: Settings › Rest timer: the Live Activity row', () async {
    await _openSettings();
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.text(liveActivityTitle), 200, scrollable: list);
    await Scrollable.ensureVisible(_t.element(find.text(liveActivityTitle)), alignment: 0.3);
    await _settle();
    expect(find.text(liveActivityDetail), findsOneWidget);
    expect(find.text('Lock-screen countdown'), findsNothing, reason: 'Android\'s row');
    final row = find.ancestor(of: find.text(liveActivityTitle), matching: find.byType(SwitchListTile));
    expect(_t.widget<SwitchListTile>(row).value, isTrue);
    expect(_t.getSize(row).height, greaterThanOrEqualTo(48));
    // Live Activities are on for the app: no status line.
    expect(await _await(_cards.availability(), 'availability'), LiveActivityAvailability.on);
    expect(find.textContaining('Live Activities are off'), findsNothing);
    await _shot('${mode}_01_settings_live_activity');
    // Off and on by the switch itself.
    await _tapInPlace(row);
    await _until(() => !_settings.restLockScreen, 'the switch to go off');
    expect((await SharedPreferences.getInstance()).getBool(RestStore.lockScreenKey), isFalse);
    await _tapInPlace(row);
    await _until(() => _settings.restLockScreen, 'the switch to go on');
    await _back();
    await _waitGone(find.byType(SettingsScreen));
  });

  late String sessionId;
  await _step('$mode: the workout starts its card: the set that is next and the workout\'s time', () async {
    expect(await _platformCards(), isEmpty, reason: 'no card before a workout');
    await _tab('Routines');
    await _tap(find.descendant(of: _routineCard(_routine), matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _waitFor(find.byType(SetDock));
    await _settle(const Duration(seconds: 1));
    sessionId = _c.session.id;
    final card = (await _cardWhen((c) => c?.sessionId == sessionId, 'the workout\'s card'))!;
    expect(await _platformCards(), [sessionId], reason: 'ActivityKit has the one card');
    final focus = _c.focusedExercise!;
    expect(card.workout, _routine);
    expect(card.headline, focus.exercise.name);
    expect(card.detail, matches(RegExp(r'^(Warm-up|Set) 1 of \d+ · \d+ × [\d.]+ (kg|lb)$')));
    expect(card.restEnd, isNull, reason: 'between rests');
    expect(card.clockStart, _c.activeSince, reason: 'the workout\'s honest clock');
    expect(card.buttonsAt(DateTime.now()), [RestActionKind.complete]);
    await _shot('${mode}_02_between_rests_app');
    await _shot('${mode}_03_between_rests_island', where: 'island');
    expect(_cards.shown?.sessionId, sessionId, reason: 'the same card after the app came back');
    expect(await _platformCards(), [sessionId], reason: 'still one card');
  });

  await _step('$mode: a rest counts down on the card; the app\'s +15 moves it', () async {
    while (!_rest.isRunning) {
      if (_entries(_c) > 6) fail('No rest started');
      await _log();
    }
    await _waitFor(find.byKey(RestTimerBar.runningKey));
    var card = (await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card to count the rest down'))!;
    expect(card.restStart, _rest.startedAt);
    expect(card.restOver, startsWith('Time for '));
    expect(card.buttonsAt(DateTime.now()), [
      RestActionKind.complete,
      RestActionKind.minus15,
      RestActionKind.plus15,
      RestActionKind.skip,
    ]);
    expect(card.target?.generation, _rest.generation);
    final before = _rest.endsAt!;
    await _tapInPlace(find.bySemanticsLabel('15 seconds more rest'));
    card = (await _cardWhen((c) => c?.restEnd != before, 'the card to follow +15'))!;
    expect(card.restEnd!.difference(before).inSeconds, 15);
    expect(card.restEnd, _rest.endsAt);
    // Long enough to still count down in the host's screenshots.
    for (var i = 0; i < 4; i++) {
      await _tapInPlace(find.bySemanticsLabel('15 seconds more rest'));
    }
    await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card on the longer rest');
    await _shot('${mode}_04_resting_app');
    await _shot('${mode}_05_resting_island', where: 'island');
    await _shot('${mode}_06_resting_cover', where: 'cover');
  });

  await _step('$mode: the card\'s +15 and −15 reach the app, once per tap', () async {
    if (!_rest.isRunning) {
      await _log();
      await _waitFor(find.byKey(RestTimerBar.runningKey));
    }
    await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card on this rest');
    final target = _cards.shown!.target!;
    final before = _rest.endsAt!;
    final id = 'la-flow-plus15-once-$mode';
    expect(await _cardButton(RestActionKind.plus15, target, id: id), isTrue, reason: 'taken live');
    expect(_rest.endsAt!.difference(before).inMilliseconds, closeTo(15000, 1500));
    final once = _rest.endsAt;
    // The same tap again (kept as well, its answer late): once.
    expect(await _cardButton(RestActionKind.plus15, target, id: id), isTrue);
    expect(_rest.endsAt, once, reason: 'the same tap counts once');
    await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card to follow the card\'s +15');
    final minusTarget = _cards.shown!.target!;
    expect(await _cardButton(RestActionKind.minus15, minusTarget), isTrue);
    expect(once!.difference(_rest.endsAt!).inMilliseconds, closeTo(15000, 1500));
    await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card to follow −15');
    // Another workout's tap isn't taken: the platform keeps it.
    final foreign = RestActionTarget(sessionId: 'not-this-workout', generation: target.generation);
    expect(await _cardButton(RestActionKind.skip, foreign), isFalse);
    expect(_rest.isRunning, isTrue);
  });

  await _step('$mode: the rest over: the card goes stale, with Complete set and Done', () async {
    while (_rest.isRunning && _rest.remainingSeconds > 17) {
      await _t.tap(find.bySemanticsLabel('15 seconds less rest'));
      await _pumpFor(const Duration(milliseconds: 150));
    }
    await _waitFor(find.byKey(RestTimerBar.overtimeKey), timeout: const Duration(seconds: 25));
    final card = (await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card on the rest that ran out'))!;
    final now = DateTime.now();
    expect(card.restEnd!.isBefore(now), isTrue, reason: 'its end has passed: stale');
    expect(card.buttonsAt(now), [RestActionKind.complete, RestActionKind.skip], reason: 'Skip reads Done');
    expect(card.restOver, matches(RegExp(r'^Time for .+ · \d+ × [\d.]+ (kg|lb)$')));
    await _shot('${mode}_07_rest_over_island', where: 'island');
    await _shot('${mode}_08_rest_over_cover', where: 'cover');
    // Done on the card ends the rest in the app.
    final target = _cards.shown!.target!;
    expect(await _cardButton(RestActionKind.skip, target), isTrue);
    expect(_rest.isActive, isFalse);
    await _waitGone(find.byKey(RestTimerBar.overtimeKey));
    await _cardWhen((c) => c != null && c.restEnd == null, 'the card between rests');
    expect(_cards.shown!.buttonsAt(DateTime.now()), [RestActionKind.complete]);
  });

  await _step('$mode: the card\'s Complete set logs the next set and starts its rest', () async {
    final target = _cards.shown!.target!;
    final next = _c.nextUpLabel(_settings.unit);
    expect(target.next, next, reason: 'the card names the set the dock logs');
    final sets = _entries(_c);
    expect(await _cardButton(RestActionKind.complete, target), isTrue);
    await _until(() => _entries(_c) == sets + 1, 'the set to be logged');
    // A second Complete set on the old target: stale, nothing logged.
    expect(await _cardButton(RestActionKind.complete, target), isTrue, reason: 'taken, and dropped as stale');
    expect(_entries(_c), sets + 1, reason: 'never twice');
    if (_rest.isActive) {
      await _cardWhen((c) => c?.restEnd == _rest.endsAt, 'the card on the next rest');
    }
    expect(_cards.shown!.target!.generation, _rest.generation);
    expect(await _platformCards(), [sessionId], reason: 'still one card');
    await _shot('${mode}_09_card_complete_set_app');
  });

  await _step('$mode: a tap on the card opens the minimised workout', () async {
    if (_rest.isActive) _rest.skip();
    await _tapInPlace(find.byTooltip('Minimise workout'));
    await _waitGone(find.byType(ActiveSessionScreen));
    await _tab('Home');
    await _waitFor(find.byType(WorkoutInProgressBar));
    // Minimised: the card stays, the workout's.
    await _cardWhen((c) => c?.sessionId == sessionId, 'the minimised workout\'s card');
    expect(await _platformCards(), [sessionId]);
    await _shot('${mode}_10_minimised_island', where: 'island');
    await _cardLink(sessionId);
    await _waitFor(find.byType(ActiveSessionScreen));
    await _waitFor(find.byType(SetDock));
    expect(_c.session.id, sessionId);
    // A second tap with the workout up does nothing more.
    await _cardLink(sessionId);
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(await _platformCards(), [sessionId], reason: 'the same card, not a second');
  });

  await _step('$mode: the lock-screen switch off: no card (ActivityKit too); on: it is back', () async {
    await _settings.setRestLockScreen(false);
    await _cardWhen((c) => c == null, 'the card to go');
    expect(await _platformCards(), isEmpty, reason: 'ActivityKit ended it');
    // A rest with the switch off starts none.
    await _log();
    await _settle();
    expect(_cards.shown, isNull);
    expect(await _platformCards(), isEmpty);
    await _shot('${mode}_11_switch_off_island', where: 'island');
    expect(await _platformCards(), isEmpty, reason: 'none after the app came back either');
    await _settings.setRestLockScreen(true);
    await _cardWhen((c) => c?.sessionId == sessionId, 'the card to come back');
    expect(await _platformCards(), [sessionId]);
  });

  await _step('$mode: ${mode == 'dark' ? 'Finish' : 'Discard'} ends the card', () async {
    if (_rest.isActive) _rest.skip();
    await _settle();
    if (mode == 'dark') {
      await _tapInPlace(find.text('Finish').first);
      await _settle(const Duration(seconds: 1));
      if (find.byType(WorkoutSummaryScreen).evaluate().isEmpty && find.text('Finish').evaluate().length > 1) {
        await _tapInPlace(find.text('Finish').last);
      }
      await _waitFor(find.byType(WorkoutSummaryScreen));
      await _settle(const Duration(seconds: 2));
    } else {
      final list = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;
      await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
      await _tap(find.text('Discard workout'));
      await _waitFor(find.text('Discard this workout?'));
      await _tap(find.text('Discard').last);
      await _waitGone(find.byType(ActiveSessionScreen));
    }
    await _cardWhen((c) => c == null, 'the card to go');
    expect(await _platformCards(), isEmpty, reason: 'ActivityKit ended it');
    await _shot('${mode}_12_${mode == 'dark' ? 'finished' : 'discarded'}_island', where: 'island');
    expect(await _platformCards(), isEmpty);
    if (mode == 'dark') {
      final keep = find.text('Keep original');
      if (keep.evaluate().isNotEmpty) await _tap(keep);
      await _tapInPlace(find.text('Done'));
      await _waitFor(find.byType(MainShell));
      await _settle();
    }
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P8 part 4: the iOS Live Activity, dark and light', timeout: Timeout.none, (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
      RestStore.lockScreenKey,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    // No permission card in the way (P4's test covers it).
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/la_shots')..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    await _settle();
    final cards = _shell.read<LiveActivityService?>();
    if (!Platform.isIOS) {
      await _step('Android: no Live Activity service (the countdown notification is the lock screen)', () async {
        expect(cards, isNull);
      });
      return;
    }
    expect(cards, isNotNull, reason: 'iOS has the card service');
    _cards = cards!;
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      for (final MapEntry(:key, :value) in before.entries) {
        switch (value) {
          case null:
            await prefs.remove(key);
          case final bool b:
            await prefs.setBool(key, b);
          case final String s:
            await prefs.setString(key, s);
          case final int i:
            await prefs.setInt(key, i);
        }
      }
      debugPrint('LA MODE done');
    }
  });
}
