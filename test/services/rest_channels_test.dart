import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_sounds.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

/// The rest-over sound (roadmap P7, H22): the Android channel matrix (one
/// versioned pair per sound and vibration, as a channel's sound can't
/// change), the bundled files on both platforms, and the service moving the
/// alert to a new sound's channels.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final choices = [
    for (final sound in RestSound.values)
      for (final vibrate in const [true, false])
        for (final onSilent in const [true, false]) RestAlertSound(sound, vibrate: vibrate, onSilent: onSilent),
  ];

  group('the channel matrix', () {
    test('every choice has a pair of its own, versioned; nothing else is mistaken for one', () {
      final alarmIds = {for (final c in choices) RestChannels.alarmId(c)};
      final inAppIds = {
        for (final s in RestSound.values)
          for (final onSilent in const [true, false]) RestChannels.inAppId(s, onSilent: onSilent),
      };
      expect(alarmIds, hasLength(choices.length));
      expect(inAppIds, hasLength(RestSound.values.length * 2));
      expect(alarmIds.intersection(inAppIds), isEmpty);
      for (final id in [...alarmIds, ...inAppIds]) {
        expect(id, contains('_v${RestChannels.version}_'), reason: id);
        expect(RestChannels.isOurs(id), isTrue, reason: id);
      }
      expect(RestChannels.alarmId(const RestAlertSound(RestSound.bell)),
          'rest_end_v${RestChannels.version}_bell${RestSound.bell.version}_buzz_alarm');
      expect(RestChannels.alarmId(const RestAlertSound(RestSound.bell, onSilent: false)),
          'rest_end_v${RestChannels.version}_bell${RestSound.bell.version}_buzz');
      // P4's pair is ours too (deleted once the new one exists); the
      // countdown's channel is not.
      expect(RestChannels.legacyIds.every(RestChannels.isOurs), isTrue);
      expect(RestChannels.isOurs('rest_countdown'), isFalse);
      expect(RestChannels.all.map((c) => c.id).toSet(), {...alarmIds, ...inAppIds});
    });

    test('heads-up: high, with the sound and vibration chosen; in the app: default, never vibrating', () {
      for (final choice in choices) {
        final alarm = RestChannels.alarm(choice);
        final file = choice.sound.androidResource;
        expect(alarm.importance, Importance.high);
        expect(alarm.enableVibration, choice.vibrate);
        expect(alarm.playSound, choice.sound != RestSound.none);
        expect((alarm.sound as RawResourceAndroidNotificationSound?)?.sound, file);
        final usage = choice.onSilent ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification;
        expect(alarm.audioAttributesUsage, usage, reason: 'silent mode mutes notifications, not alarms');
        final inApp = RestChannels.inApp(choice.sound, onSilent: choice.onSilent);
        expect(inApp.audioAttributesUsage, usage);
        expect(inApp.importance, Importance.defaultImportance, reason: 'no heads-up over the workout');
        expect(inApp.enableVibration, isFalse, reason: 'the app buzzes by itself');
        expect(inApp.playSound, alarm.playSound);
        expect((inApp.sound as RawResourceAndroidNotificationSound?)?.sound, file);
      }
      expect(RestChannels.alarm(const RestAlertSound(RestSound.phone)).sound, isNull, reason: "the phone's own");
    });

    test('sounds are stored by id; anything unknown is the phone\'s default', () {
      for (final s in RestSound.values) {
        expect(RestSound.byId(s.id), s);
      }
      expect(RestSound.byId('gong'), RestSound.phone);
      expect(RestSound.byId(null), RestSound.phone);
    });
  });

  group('the bundled files', () {
    final raw = Directory('android/app/src/main/res/raw');
    final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    final ios = Directory('ios/Runner/Sounds');
    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();

    test('each sound is an Ogg in res/raw, kept from resource shrinking', () {
      for (final s in RestSound.bundled) {
        final file = File('${raw.path}/${s.androidResource}.ogg');
        expect(file.existsSync(), isTrue, reason: file.path);
        expect(file.readAsBytesSync().take(4), 'OggS'.codeUnits, reason: '${file.path} is Ogg');
        expect(keep, contains('@raw/${s.androidResource}'), reason: 'R8 would drop a sound only Dart names');
      }
      final named = {for (final s in RestSound.bundled) '${s.androidResource}.ogg'};
      final present = {
        for (final f in raw.listSync().whereType<File>())
          if (f.path.endsWith('.ogg')) f.uri.pathSegments.last,
      };
      expect(present, named, reason: 'no sound file without a RestSound, and none missing');
    });

    test('each sound is a CAF in the iOS bundle (copied as a resource of Runner)', () {
      for (final s in RestSound.bundled) {
        final name = s.iosFile!;
        final file = File('${ios.path}/$name');
        expect(file.existsSync(), isTrue, reason: file.path);
        expect(file.readAsBytesSync().take(4), 'caff'.codeUnits, reason: '$name is CAF');
        expect(file.lengthSync(), lessThan(200 * 1024));
        expect(project, contains('/* $name in Resources */ = {isa = PBXBuildFile;'), reason: name);
        expect(RegExp('\\w+ /\\* $name in Resources \\*/,').hasMatch(project), isTrue,
            reason: '$name is in the Resources build phase');
      }
    });
  });

  group('the service', () {
    late FakeNotificationsGateway os;
    setUp(() => os = FakeNotificationsGateway());

    test("init makes the chosen sound's pair and the lock screen's, and deletes P4's and the old countdown's", () async {
      final service = RestAlertService(os);
      await service.init(sound: const RestAlertSound(RestSound.chime, vibrate: false));
      expect(os.channelLog, ['chime still']);
      expect(os.androidChannels, {
        'workout_ongoing',
        RestChannels.alarmId(const RestAlertSound(RestSound.chime, vibrate: false)),
        RestChannels.inAppId(RestSound.chime),
      });
    });

    test('a new sound moves the pending alert to its channels; the same sound again does nothing', () async {
      await FakeClock().run(() async {
        final service = RestAlertService(os);
        await service.init();
        service.setEnd(RestEndAlert(endsAt: DateTime(2026, 1, 5, 18, 1, 30), exercise: 'Bench Press'));
        await service.settled;
        expect(os.sounds[RestAlertService.endId], RestAlertSound.fallback);

        os.log.clear();
        const bell = RestAlertSound(RestSound.bell);
        service.setSound(bell);
        await service.settled;
        expect(os.channelLog.last, 'bell');
        expect(os.log, ['cancel 1114', 'schedule exact 18:01:30 in-app']);
        expect(os.sounds[RestAlertService.endId], bell);
        expect(os.androidChannels, containsAll([RestChannels.alarmId(bell), RestChannels.inAppId(RestSound.bell)]));
        expect(os.androidChannels, isNot(contains(RestChannels.alarmId(RestAlertSound.fallback))));

        os.log.clear();
        service.setSound(bell);
        await service.settled;
        expect(os.log, isEmpty);
        expect(os.channelLog, hasLength(2));
      });
    });

    test('a new language names the channels again (Android renames them in place); the alert stays', () async {
      await FakeClock().run(() async {
        final service = RestAlertService(os);
        await service.init();
        service.setEnd(RestEndAlert(endsAt: DateTime(2026, 1, 5, 18, 1, 30), exercise: 'Bench Press'));
        await service.settled;
        os.log.clear();
        L10n.apply(AppLanguage.arabic);
        addTearDown(L10n.reset);
        expect(RestChannels.alarm(RestAlertSound.fallback).name, 'مؤقت الراحة');
        expect(PluginNotificationsGateway.ongoingChannel.name, 'تمرين جارٍ');
        // Settings changed (the language): the sound is handed over again.
        service.setSound(RestAlertSound.fallback);
        await service.settled;
        expect(os.channelLog, hasLength(2), reason: 'made again, under their new names');
        expect(os.log, isEmpty, reason: 'the alert is on the same channel still');
        service.setSound(RestAlertSound.fallback);
        await service.settled;
        expect(os.channelLog, hasLength(2), reason: 'nothing changed since');
      });
    });

    test("a new sound before the timer asked anything leaves a killed run's alarm alone", () async {
      final service = RestAlertService(os);
      await service.init();
      os.pending[RestAlertService.endId] = DateTime(2030);
      service.setSound(const RestAlertSound(RestSound.plates));
      await service.settled;
      expect(os.log, isEmpty);
      expect(os.pending, contains(RestAlertService.endId));
    });

    test('a preview plays the sound once, through the in-app notification, and is taken down', () {
      fakeAsync((async) {
        final service = RestAlertService(os);
        service.init();
        async.flushMicrotasks();
        bool? played;
        service.previewSound(const RestAlertSound(RestSound.countdown)).then((p) => played = p);
        async.flushMicrotasks();
        expect(played, isTrue);
        expect(os.previews, [const RestAlertSound(RestSound.countdown)]);
        async.elapse(RestAlertService.previewFor);
        expect(os.log, contains('cancel ${RestAlertService.previewId}'));

        // No sound has nothing to play; a service that didn't start can't.
        service.previewSound(const RestAlertSound(RestSound.none)).then((p) => played = p);
        async.flushMicrotasks();
        expect((played, os.previews.length), (true, 1));
        // Notifications blocked: posted, it would make no sound, so nothing
        // is posted and the picker says why.
        os.notificationsAllowed = false;
        service.previewSound(const RestAlertSound(RestSound.chime)).then((p) => played = p);
        async.flushMicrotasks();
        expect((played, os.previews.length), (false, 1));
        os.notificationsAllowed = true;
        final dead = RestAlertService(FakeNotificationsGateway()..initError = StateError('no plugin'));
        dead.init();
        async.flushMicrotasks();
        dead.previewSound(const RestAlertSound(RestSound.bell)).then((p) => played = p);
        async.flushMicrotasks();
        expect(played, isFalse);
      });
    });

    test('the alert and the countdown carry the rest\'s payload and buttons', () async {
      await FakeClock().run(() async {
        final service = RestAlertService(os);
        await service.init();
        final ends = DateTime(2026, 1, 5, 18, 1, 30);
        final target = RestActionTarget(sessionId: 's1', generation: 2, endsAt: ends);
        service
          ..setEnd(RestEndAlert(endsAt: ends, next: 'Set 2', inApp: false, target: target, canComplete: true))
          ..setOngoing(RestOngoing(endsAt: ends, title: 'Resting', body: 'Next: Set 2', target: target, canComplete: true));
        await service.settled;
        expect(RestActionTarget.decode(os.payloads[RestAlertService.endId]), target);
        expect(os.completeActions[RestAlertService.endId], isTrue, reason: "iOS's Complete set");
        expect(RestActionTarget.decode(os.ongoingPayloads[RestAlertService.ongoingId]), target);
        expect([for (final (k, label) in os.ongoingActions[RestAlertService.ongoingId]!) '${k.id}:$label'],
            ['complete:Complete set', 'plus15:+15', 'skip:Skip']);
      });
    });
  });

  group('on the plugin', () {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<MethodCall> calls;
    List<Map<String, Object?>> existing = [];

    Map<String, Object?> stored(String id) => {
          'id': id,
          'name': id,
          'description': '',
          'showBadge': true,
          'importance': Importance.high.value,
          'bypassDnd': false,
          'playSound': true,
          'enableLights': false,
          'enableVibration': true,
          'ledColor': 0,
          'audioAttributesUsage': AudioAttributesUsage.notification.value,
        };

    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'initialize' || 'canScheduleExactNotifications' => true,
          'getNotificationChannels' => existing,
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    Map<dynamic, dynamic> last(String method) => calls.lastWhere((c) => c.method == method).arguments as Map;

    test("Android: the pair and the lock screen's are made, the other end-alert channels and the old countdown's deleted",
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance = AndroidFlutterLocalNotificationsPlugin();
      const bell = RestAlertSound(RestSound.bell, vibrate: false);
      existing = [
        stored('rest_timer'),
        stored('rest_timer_inapp'),
        stored('rest_countdown'),
        stored(RestChannels.alarmId(RestAlertSound.fallback)),
        stored(RestChannels.alarmId(bell)),
        stored('someone_else'),
      ];
      await RestAlertService(PluginNotificationsGateway()).init(sound: bell);
      final created = [
        for (final c in calls.where((c) => c.method == 'createNotificationChannel')) (c.arguments as Map)['id'],
      ];
      expect(created, ['workout_ongoing', RestChannels.alarmId(bell), RestChannels.inAppId(RestSound.bell)]);
      // Shown on the lock screen (phones hide silent notifications there),
      // yet without a sound or a buzz.
      final ongoing = calls
          .firstWhere((c) => c.method == 'createNotificationChannel' && (c.arguments as Map)['id'] == 'workout_ongoing')
          .arguments as Map;
      expect((ongoing['importance'], ongoing['playSound'], ongoing['enableVibration']),
          (Importance.defaultImportance.value, false, false));
      final alarm = calls.firstWhere(
          (c) => c.method == 'createNotificationChannel' && (c.arguments as Map)['id'] == RestChannels.alarmId(bell));
      expect((alarm.arguments as Map)['sound'], 'rest_bell');
      expect((alarm.arguments as Map)['enableVibration'], isFalse);
      final deleted = [for (final c in calls.where((c) => c.method == 'deleteNotificationChannel')) c.arguments];
      expect(deleted, ['rest_timer', 'rest_timer_inapp', 'rest_countdown', RestChannels.alarmId(RestAlertSound.fallback)]);
    });

    test('Android: the alert names its channel and sound; the countdown its buttons, handled in the background',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance = AndroidFlutterLocalNotificationsPlugin();
      existing = [];
      // Android's side of the Xiaomi layout (WorkoutNotificationDecorator.kt).
      final decorated = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PluginNotificationsGateway.deviceChannel, (call) async {
        if (call.method == 'decorateOngoing') decorated.add(call.arguments);
        return false;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PluginNotificationsGateway.deviceChannel, null));
      final gateway = PluginNotificationsGateway();
      await gateway.initialize();
      expect(last('initialize')['dispatcher_handle'], isNotNull,
          reason: 'a background handler is registered for the buttons');
      const sound = RestAlertSound(RestSound.roundBell);
      await gateway.schedule(
        id: 1114,
        at: DateTime.now().add(const Duration(minutes: 1)),
        title: 'Rest over',
        body: 'Next: Set 2',
        exact: true,
        inApp: false,
        sound: sound,
        payload: 'p',
      );
      final alert = last('zonedSchedule');
      final android = alert['platformSpecifics'] as Map;
      expect(android['channelId'], RestChannels.alarmId(sound));
      expect((android['sound'], android['enableVibration']), ('rest_round_bell', true));
      expect(alert['payload'], 'p');

      await gateway.showOngoing(
        id: 1115,
        endsAt: DateTime.now().add(const Duration(minutes: 1)),
        title: 'Resting',
        body: 'Next: Set 2',
        timeout: const Duration(minutes: 6),
        payload: 'q',
        actions: [
          for (final k in [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]) (k, k.label),
        ],
      );
      final countdown = last('show');
      final actions = (countdown['platformSpecifics'] as Map)['actions'] as List;
      expect([for (final a in actions) (a['id'], a['showsUserInterface'], a['cancelNotification'])], [
        ('complete', false, false),
        ('plus15', false, false),
        ('skip', false, true),
      ]);
      expect(countdown['payload'], 'q');
      // Then Android is asked to put the buttons in its own layout, where
      // the phone hides them (HyperOS, 22 Oct).
      expect(decorated, [1115]);
      final details = countdown['platformSpecifics'] as Map;
      expect(details['chronometerCountDown'], isTrue);
      expect((details['channelId'], details['onlyAlertOnce'], details['playSound'], details['enableVibration']),
          ('workout_ongoing', true, false, false));
      expect(details['visibility'], NotificationVisibility.public.index);

      // Past zero: the time since the end, counting up.
      await gateway.showOngoing(
        id: 1115,
        endsAt: DateTime.now().subtract(const Duration(seconds: 30)),
        title: 'Rest over',
        body: 'Next: Set 2',
        timeout: const Duration(minutes: 4),
        countsUp: true,
      );
      final over = last('show')['platformSpecifics'] as Map;
      expect((over['usesChronometer'], over['chronometerCountDown']), (true, false));

      // A paused workout: no clock running.
      await gateway.showOngoing(
        id: 1115,
        endsAt: DateTime.now().subtract(const Duration(minutes: 20)),
        title: 'Workout paused',
        body: 'Bench Press · Set 3 of 4 · 8 × 60 kg',
        timeout: const Duration(hours: 4),
        countsUp: true,
        chronometer: false,
      );
      final paused = last('show')['platformSpecifics'] as Map;
      expect((paused['usesChronometer'], paused['showWhen']), (false, false));
      expect(decorated, [1115], reason: 'no buttons, nothing to put in a layout');
    });

    test('iOS: the rest_end category with Complete set; the alert names the bundled file', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      FlutterLocalNotificationsPlatform.instance = IOSFlutterLocalNotificationsPlugin();
      final gateway = PluginNotificationsGateway();
      await gateway.initialize();
      final categories = {
        for (final c in last('initialize')['notificationCategories'] as List) c['identifier']: c['actions'] as List,
      };
      // One per language, both made at start: iOS takes a category's words
      // only then.
      expect(categories.keys,
          {PluginNotificationsGateway.restEndCategory, PluginNotificationsGateway.restEndCategoryArabic});
      for (final (id, label) in [
        (PluginNotificationsGateway.restEndCategory, 'Complete set'),
        (PluginNotificationsGateway.restEndCategoryArabic, 'إكمال المجموعة'),
      ]) {
        final actions = categories[id]!;
        expect((actions.single['identifier'], actions.single['title']), ('complete', label), reason: id);
        expect(actions.single['options'], isEmpty, reason: 'handled without opening the app');
      }

      await gateway.schedule(
        id: 1114,
        at: DateTime.now().add(const Duration(minutes: 1)),
        title: 'Rest over',
        body: 'Next: Set 2',
        exact: true,
        inApp: false,
        sound: const RestAlertSound(RestSound.chime),
        completeAction: true,
      );
      final ios = last('zonedSchedule')['platformSpecifics'] as Map;
      expect((ios['sound'], ios['categoryIdentifier'], ios['presentSound']), ('rest_chime.caf', 'rest_end', true));

      // In Arabic, the Arabic one: at once, with no new start.
      L10n.apply(AppLanguage.arabic);
      addTearDown(L10n.reset);
      await gateway.schedule(
        id: 1114,
        at: DateTime.now().add(const Duration(minutes: 1)),
        title: 'Rest over',
        body: 'Next: Set 2',
        exact: true,
        inApp: false,
        sound: const RestAlertSound(RestSound.chime),
        completeAction: true,
      );
      expect((last('zonedSchedule')['platformSpecifics'] as Map)['categoryIdentifier'], 'rest_end_ar');
      L10n.reset();

      await gateway.schedule(
        id: 1114,
        at: DateTime.now().add(const Duration(minutes: 1)),
        title: 'Rest over',
        body: 'Rest over',
        exact: true,
        inApp: false,
        sound: const RestAlertSound(RestSound.none),
      );
      final silent = last('zonedSchedule')['platformSpecifics'] as Map;
      expect((silent['presentSound'], silent['categoryIdentifier']), (false, null));
    });
  });
}
