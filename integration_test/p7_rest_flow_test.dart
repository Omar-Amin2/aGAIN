// P7 (rest, part 1) walked through the real app on a phone or simulator, in
// dark and then light mode: Settings › Rest timer's Sound and Vibrate rows
// and the sound picker; the lock screen's Complete set / +15 / Skip reaching
// the workout through the real isolate port (`deliverRestAction`, exactly
// what the plugin's background isolate calls), on screen and minimised;
// a tap kept while the app was closed, replayed when the workout opens;
// and the late-alert card's dontkillmyapp.com link (Android's layout).
// On an install with the demo data (Alex Demo, Intermediate):
//
//   flutter test integration_test/p7_rest_flow_test.dart \
//     --dart-define=DEMO_DATA=true -d <device>
//
// Each step prints "P7 ✓ <step>" as it passes. With
// --dart-define=REST_SHOTS=true it also stops at each screen worth a
// screenshot: it prints "P7 SHOT <name>" and waits (up to 60 s, pumping
// frames) for a file of that name in the app's Documents/p7_shots folder,
// which the host writes once it has taken the screenshot (on a simulator:
// `xcrun simctl io <udid> screenshot`, then a touch in the app's data
// container). Before each pass it prints "P7 MODE <dark|light>" so the host
// can match the simulator's appearance. The workouts it starts are
// discarded; the sound, vibration, theme, permission and nudge preferences
// it touches are put back at the end.
//
// The lock screen itself can't be driven from a test: the taps are handed
// to the app's port as the plugin's isolate hands them, with the payload
// the countdown / the iOS alert carries (`RestActionTarget`).
//
// Note: `flutter test` on a device uninstalls the app when the run ends,
// and the install's data goes with it. Run it on a simulator kept for
// testing; `flutter run --dart-define=DEMO_DATA=true` (or installing a
// DEMO_DATA build) afterwards brings the demo data back.
import 'dart:io';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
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
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/utils/app_platform.dart';
import 'package:workout_tracker/widgets/glass.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';
import 'package:workout_tracker/widgets/resume_banner.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

const _shots = bool.fromEnvironment('REST_SHOTS');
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

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

/// Taps [f] where it is, as a lifter would (see rest_flow_test.dart).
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
  debugPrint('P7 ▶ $name');
  await body();
  debugPrint('P7 ✓ $name');
}

/// Holds the screen for the host's screenshot [name]; nothing without
/// REST_SHOTS.
Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('P7 SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell));

/// Read once the shell is up: it is offstage under Settings and the sheets.
late SettingsController _settings;
late LiveWorkout _live;
RestStore get _store => _settings.rest;
BuildContext get _session => _t.element(find.byType(SetDock));
ActiveSessionController get _c => Provider.of<ActiveSessionController>(_session, listen: false);
RestTimerController get _rest => Provider.of<RestTimerController>(_session, listen: false);

/// Every entry [c] has logged, warm-ups too (`totalSets` leaves them out,
/// and a lock-screen Complete set can log a warm-up).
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

/// Scrolls [f] (in a lazily built list) to [alignment] of [scrollable].
Future<void> _scrollTo(Finder f, Finder scrollable, {double alignment = 0.05}) async {
  await _t.scrollUntilVisible(f, 200, scrollable: scrollable);
  await Scrollable.ensureVisible(_t.element(f.first), alignment: alignment);
  await _settle();
}

/// Taps the dock's Log once and lets the set land.
Future<void> _log() async {
  await _t.tap(find.byType(LogSetButton));
  await _settle(const Duration(milliseconds: 900));
}

Finder get _soundRow => find.bySemanticsLabel(RegExp(r'^Sound, .*, change$'));

/// A lock-screen tap handed to the app as the plugin's background isolate
/// hands it: through the main isolate's port, which must answer.
Future<void> _lockScreenTap(RestActionKind kind, RestActionTarget target, {DateTime? at}) async {
  final delivery = await deliverRestAction(
    RestAction(kind: kind, target: target, at: at ?? DateTime.now()),
    lookup: IsolateNameServer.lookupPortByName,
    enqueue: (_) async => fail('the app\'s port didn\'t answer the ${kind.id} tap'),
  );
  expect(delivery, RestDelivery.live);
  await _settle(const Duration(milliseconds: 900));
}

/// What the countdown (Android) / the rest-over alert (iOS) carries for the
/// rest on screen now.
RestActionTarget get _shownTarget => RestActionTarget(
  sessionId: _c.session.id,
  generation: _rest.generation,
  endsAt: _rest.isRunning ? _rest.endsAt : null,
  next: _rest.next,
);

Future<void> _pass(String mode) async {
  debugPrint('P7 MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settings.setRestSound(RestSound.phone);
  await _settings.setRestVibrate(true);
  await _settle(const Duration(seconds: 1));

  await _step('$mode: Settings › Rest timer: Sound and Vibrate', () async {
    await _openSettings();
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    await _scrollTo(find.text('Sound'), list, alignment: 0.3);
    expect(_soundRow, findsOneWidget);
    expect(find.bySemanticsLabel('Sound, Phone\'s default, change'), findsOneWidget);
    expect(find.text('When rest is over'), findsOneWidget);
    expect(find.text('Vibrate'), findsOneWidget);
    expect(
      find.text(
        AppPlatform.isIOS
            ? 'When rest is over in the app. With the phone locked, iOS follows its Sounds & Haptics settings.'
            : 'When rest is over, in the app and on the lock screen',
      ),
      findsOneWidget,
    );
    expect(_t.getSize(_soundRow).height, greaterThanOrEqualTo(48));
    await _shot('${mode}_01_settings_sound_vibrate');
  });

  await _step('$mode: the sound picker', () async {
    await _tapInPlace(_soundRow);
    await _waitFor(find.byType(RestSoundPicker));
    expect(find.text('Rest-over sound'), findsOneWidget);
    expect(find.text('Tap a sound to hear it.'), findsOneWidget);
    final picker = find.byType(RestSoundPicker);
    for (final s in RestSound.values) {
      expect(
        find.descendant(of: picker, matching: find.text(s.label)),
        findsOneWidget,
        reason: s.label,
      );
    }
    await _shot('${mode}_02_sound_picker');
  });

  var silent = false;
  await _step('$mode: Bell picked, kept, played (or the sheet says why not)', () async {
    final picker = find.byType(RestSoundPicker);
    await _tapInPlace(find.descendant(of: picker, matching: find.text(RestSound.bell.label)));
    await _until(() => _settings.restSound == RestSound.bell, 'Bell to be picked');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RestAlertSound.soundKey), 'bell');
    await _settle(const Duration(seconds: 1));
    silent = find.textContaining('Nothing to hear').evaluate().isNotEmpty;
    debugPrint('P7 note: the preview ${silent ? 'played nothing (notifications off)' : 'played'}');
    await _shot('${mode}_03_sound_picked_bell');
    // The row already picked, tapped again: plays again, stays picked.
    await _tapInPlace(find.descendant(of: picker, matching: find.text(RestSound.bell.label)));
    await _settle();
    expect(_settings.restSound, RestSound.bell);
    await _tapInPlace(find.descendant(of: picker, matching: find.text('Done')));
    await _waitGone(find.byType(RestSoundPicker));
    expect(find.bySemanticsLabel('Sound, Bell, change'), findsOneWidget);
  });

  await _step('$mode: Vibrate off persists', () async {
    final vibrate = find.ancestor(of: find.text('Vibrate'), matching: find.byType(SwitchListTile));
    final target = vibrate.evaluate().isNotEmpty ? vibrate : find.text('Vibrate');
    await _tapInPlace(target);
    await _until(() => !_settings.restVibrate, 'Vibrate to go off');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(RestAlertSound.vibrateKey), isFalse);
    expect(_settings.restAlertSound, const RestAlertSound(RestSound.bell, vibrate: false));
    await _shot('${mode}_04_settings_bell_vibrate_off');
    await _settings.setRestVibrate(true);
    await _back();
    await _waitGone(find.byType(SettingsScreen));
  });

  late String sessionId;
  await _step('$mode: resting; +15 from the lock screen, once per tap', () async {
    await _tab('Routines');
    await _tap(find.descendant(of: _routineCard(_routine), matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    expect(find.byType(RestPermissionCard), findsNothing, reason: 'asked before the test');
    sessionId = _c.session.id;
    while (!_rest.isRunning) {
      if (_entries(_c) > 6) fail('No rest started');
      await _log();
    }
    await _waitFor(find.byKey(RestTimerBar.runningKey));
    // The lifter leaves; the countdown / alert carry this rest.
    _rest.onLifecycle(AppLifecycleState.paused);
    final target = _shownTarget;
    expect(target.next, _c.nextUpLabel(_settings.unit), reason: 'the payload names the set Complete set logs');
    final before = _rest.endsAt!;
    final tappedAt = DateTime.now();
    await _lockScreenTap(RestActionKind.plus15, target, at: tappedAt);
    // 15 s on (re-timed from now, so within a few ms).
    expect(_rest.endsAt!.difference(before).inMilliseconds, closeTo(15000, 250));
    final once = _rest.endsAt!;
    // The same tap arriving again (the port and the queue): once.
    await _lockScreenTap(RestActionKind.plus15, target, at: tappedAt);
    expect(_rest.endsAt, once, reason: 'the same tap counts once');
    _rest.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(_rest.isRunning, isTrue);
    await _shot('${mode}_05_lock_plus15');
  });

  await _step('$mode: Complete set from the countdown logs the next set and starts its rest', () async {
    _rest.onLifecycle(AppLifecycleState.paused);
    final old = _shownTarget;
    final sets = _entries(_c);
    final next = _c.nextUpLabel(_settings.unit);
    await _lockScreenTap(RestActionKind.complete, old);
    await _until(() => _entries(_c) == sets + 1, 'the set to be logged');
    expect(_rest.generation, greaterThan(old.generation));
    expect(_rest.isRunning, isTrue, reason: 'the rest the logged set calls for');
    expect(_rest.next, isNot(next), reason: 'the countdown names the set after it');
    // An older countdown's Complete set: stale, nothing logged.
    await _lockScreenTap(RestActionKind.complete, old);
    await _settle();
    expect(_entries(_c), sets + 1, reason: 'a stale button logs nothing');
    _rest.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    await _shot('${mode}_06_lock_complete_set');
  });

  await _step('$mode: Complete set on the rest-over alert (overtime, as iOS shows it)', () async {
    while (_rest.isRunning && _rest.remainingSeconds > 17) {
      await _t.tap(find.bySemanticsLabel('15 seconds less rest'));
      await _pumpFor(const Duration(milliseconds: 150));
    }
    await _waitFor(find.byKey(RestTimerBar.overtimeKey), timeout: const Duration(seconds: 25));
    _rest.onLifecycle(AppLifecycleState.paused);
    final target = _shownTarget;
    expect(target.endsAt, isNull, reason: 'overtime: no end to show');
    final sets = _entries(_c);
    await _lockScreenTap(RestActionKind.complete, target);
    await _until(() => _entries(_c) == sets + 1, 'the set to be logged');
    _rest.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(_rest.isRunning, isTrue);
    await _shot('${mode}_07_alert_complete_set');
  });

  await _step('$mode: Skip from the lock screen ends the rest', () async {
    _rest.onLifecycle(AppLifecycleState.paused);
    await _lockScreenTap(RestActionKind.skip, _shownTarget);
    _rest.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(_rest.isActive, isFalse);
    await _waitGone(find.byKey(RestTimerBar.runningKey));
    expect(find.byKey(RestTimerBar.overtimeKey), findsNothing);
    await _shot('${mode}_08_lock_skip');
  });

  await _step('$mode: minimised: Complete set counts on Home\'s banner', () async {
    await _log();
    await _waitFor(find.byKey(RestTimerBar.runningKey));
    await _tapInPlace(find.byTooltip('Minimise workout'));
    await _waitGone(find.byType(ActiveSessionScreen));
    await _tab('Home');
    await _waitFor(find.byType(ResumeBanner));
    final live = _live;
    final kept = live.minimised(sessionId);
    expect(kept, isNotNull);
    final sets = _entries(kept!);
    // "…, started today at 6:01 PM. 5 sets saved." (warm-ups too).
    int? banner() {
      final text = _t
          .widgetList<Text>(find.descendant(of: find.byType(ResumeBanner), matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .firstWhere((s) => s.contains('saved.'), orElse: () => '');
      final m = RegExp(r'(\d+) sets? saved\.').firstMatch(text);
      return m == null ? null : int.parse(m.group(1)!);
    }

    final shown = banner();
    expect(shown, isNotNull);
    final target = RestActionTarget(
      sessionId: sessionId,
      generation: _store.restGeneration,
      next: kept.nextUpLabel(_settings.unit),
    );
    await _lockScreenTap(RestActionKind.complete, target);
    await _until(() => _entries(kept) == sets + 1, 'the minimised set to be logged');
    await _until(() => banner() == shown! + 1, 'Home\'s banner to count it', timeout: const Duration(seconds: 5));
    await _scrollTo(
      find.byType(ResumeBanner),
      find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first,
      alignment: 0.1,
    );
    await _shot('${mode}_09_minimised_home_banner');
  });

  await _step('$mode: a tap kept while the app was away, replayed when the workout opens', () async {
    final live = _live;
    final kept = live.minimised(sessionId)!;
    final sets = _entries(kept);
    // What the background isolate keeps when nobody answers.
    await _store.queueAction(
      RestAction(
        kind: RestActionKind.complete,
        target: RestActionTarget(
          sessionId: sessionId,
          generation: _store.restGeneration,
          next: kept.nextUpLabel(_settings.unit),
        ),
        at: DateTime.now(),
      ),
    );
    expect(await _store.loadQueuedActions(), hasLength(1));
    await _tap(find.descendant(of: find.byType(ResumeBanner), matching: find.text('Resume')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _waitFor(find.text('Logged 1 set from the lock screen.'), timeout: const Duration(seconds: 5));
    expect(_entries(_c), sets + 1);
    expect(await _store.loadQueuedActions(), isEmpty, reason: 'taken by the replay');
    await _shot('${mode}_10_replayed_snackbar');
  });

  await _step('$mode: discard the test workout', () async {
    _rest.skip();
    final list = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;
    // The replay's snackbar goes first: on a taller phone (the 17 Pro Max,
    // at the merge of main into p5b) the button at the list's end sits
    // under it, and it takes the tap.
    await _waitGone(find.text('Logged 1 set from the lock screen.'));
    await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
    await _tap(find.text('Discard workout'));
    await _waitFor(find.text('Discard this workout?'));
    await _tap(find.text('Discard').last);
    await _waitGone(find.byType(ActiveSessionScreen));
    expect(await _store.loadQueuedActions(), isEmpty);
  });

  await _step('$mode: the late-alert card\'s dontkillmyapp.com link (Android\'s layout)', () async {
    final nudges = _settings.nudges;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(NudgeQueue.kLastShownDay);
    await prefs.remove(UpsellPolicy.kLastShownDay);
    await nudges.request(Nudge.lateRestAlerts);
    AppPlatform.debugIsIOS = false;
    final opened = <Uri>[];
    var opens = true;
    try {
      final nav = Navigator.of(_shell, rootNavigator: true);
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => GlassScaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: LateRestAlertsCard(
                openUrl: (u) async {
                  opened.add(u);
                  return opens;
                },
              ),
            ),
          ),
        ),
      );
      await _settle(const Duration(seconds: 1));
      final link = find.text('Other phones: dontkillmyapp.com');
      await _waitFor(link);
      await _t.ensureVisible(link);
      await _settle();
      expect(_t.getSize(find.ancestor(of: link, matching: find.byType(TextButton))).height, greaterThanOrEqualTo(48));
      await _shot('${mode}_11_late_card_link');
      await _tapInPlace(link);
      expect(opened, [LateRestAlertsCard.dontKillMyAppUrl]);
      // The browser can't open it: a snackbar says so.
      opens = false;
      await _tapInPlace(link);
      await _waitFor(find.text('Couldn\'t open dontkillmyapp.com. Try it in your browser.'));
      await _shot('${mode}_12_late_card_link_failed');
      await nav.maybePop();
      await _settle();
    } finally {
      AppPlatform.debugIsIOS = null;
    }
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P7 rest part 1 flows, dark and light', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.permissionDeclinedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
      RestAlertSound.soundKey,
      RestAlertSound.vibrateKey,
      NudgeQueue.kLastShownDay,
      NudgeQueue.kRequested,
      NudgeQueue.kLastShown,
      UpsellPolicy.kLastShownDay,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    // No permission card or exact-alarm step in the way (P4's test covers
    // them).
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p7_shots')..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    _live = _shell.read<LiveWorkout>();
    await _settle();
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
          case final List<Object?> l:
            await prefs.setStringList(key, l.cast<String>());
        }
      }
      debugPrint('P7 MODE done');
    }
  });
}
