import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/services/app_update.dart';

class _Source implements UpdateSource {
  _Source(this.facts);
  UpdateFacts? facts;
  @override
  Future<UpdateFacts?> fetch() async => facts;
}

AppVersion v(String s) => AppVersion.tryParse(s)!;

void main() {
  group('AppVersion', () {
    test('reads pubspec versions, with or without the build', () {
      expect(v('1.0.2').parts, [1, 0, 2]);
      expect(v('1.0.2').build, isNull);
      expect(v('1.0.2+12').build, 12);
      expect(v(' 2.1 ').parts, [2, 1]);
      expect(AppVersion.tryParse(''), isNull);
      expect(AppVersion.tryParse('1.0.x'), isNull);
      expect(AppVersion.tryParse('v1.0'), isNull);
    });

    test('the app\'s own version parses', () {
      expect(AppVersion.tryParse(AppInfo.version), isNotNull);
    });

    test('compares part by part, missing parts as 0', () {
      expect(v('1.0.1') < v('1.0.2'), isTrue);
      expect(v('1.0.10') < v('1.0.9'), isFalse);
      expect(v('1.0').compareTo(v('1.0.0')), 0);
      expect(v('1.9.9') < v('2.0'), isTrue);
    });

    test('the build counts only when both have one', () {
      expect(v('1.0.1+10') < v('1.0.1+11'), isTrue);
      expect(v('1.0.1+10').compareTo(v('1.0.1')), 0);
      expect(v('1.0.1+99') < v('1.0.2'), isTrue);
    });
  });

  group('AppUpdateCheck', () {
    late SharedPreferences prefs;
    var now = DateTime(2026, 11, 1, 9);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      now = DateTime(2026, 11, 1, 9);
    });

    AppUpdateCheck check(UpdateFacts? facts, {String current = '1.0.1+10'}) =>
        AppUpdateCheck(current: v(current), source: _Source(facts), prefs: prefs, clock: () => now);

    test('nothing set, nothing asked', () async {
      expect(await check(const UpdateFacts()).check(), isNull);
      expect(await check(null).check(), isNull);
    });

    test('a newer version in the store is offered', () async {
      final offer = await check(UpdateFacts(latest: v('1.0.2'), notes: 'Faster')).check();
      expect(offer!.need, UpdateNeed.optional);
      expect(offer.version, v('1.0.2'));
      expect(offer.notes, 'Faster');
    });

    test('the same version or an older one is not', () async {
      expect(await check(UpdateFacts(latest: v('1.0.1'))).check(), isNull);
      expect(await check(UpdateFacts(latest: v('1.0.0'))).check(), isNull);
      expect(await check(UpdateFacts(latest: v('1.0.1+10'))).check(), isNull);
    });

    test('a newer build of the same version is offered', () async {
      expect((await check(UpdateFacts(latest: v('1.0.1+11'))).check())!.need, UpdateNeed.optional);
    });

    test('below the minimum it is required, and offers the newest', () async {
      final offer = await check(UpdateFacts(latest: v('1.0.3'), minimum: v('1.0.2'))).check();
      expect(offer!.need, UpdateNeed.required);
      expect(offer.version, v('1.0.3'));
    });

    test('a minimum alone is enough to require it', () async {
      final offer = await check(UpdateFacts(minimum: v('1.0.2'))).check();
      expect(offer!.need, UpdateNeed.required);
      expect(offer.version, v('1.0.2'));
    });

    test('at the minimum only the optional offer is left', () async {
      final offer = await check(UpdateFacts(latest: v('1.0.3'), minimum: v('1.0.1'))).check();
      expect(offer!.need, UpdateNeed.optional);
    });

    test('"Not now" waits a week for that version, not a newer one', () async {
      final c = check(UpdateFacts(latest: v('1.0.2')));
      await c.snooze(v('1.0.2'));
      expect(await c.check(), isNull);
      now = now.add(const Duration(days: 6));
      expect(await c.check(), isNull);
      now = now.add(const Duration(days: 1));
      expect(await c.check(), isNotNull);

      await c.snooze(v('1.0.2'));
      expect(await check(UpdateFacts(latest: v('1.0.3'))).check(), isNotNull);
    });

    test('"Not now" never holds back a required update', () async {
      final c = check(UpdateFacts(latest: v('1.0.2'), minimum: v('1.0.2')));
      await c.snooze(v('1.0.2'));
      expect((await c.check())!.need, UpdateNeed.required);
    });

    test('a source that throws asks for nothing', () async {
      final c = AppUpdateCheck(current: v('1.0.1'), source: _Throws(), prefs: prefs);
      expect(await c.check(), isNull);
    });
  });

  group('AppStorePage', () {
    test('the App Store app first, then its web page', () {
      expect(AppStorePage.urlsFor(TargetPlatform.iOS).map((u) => u.toString()), [
        'itms-apps://apps.apple.com/app/id6822027386',
        'https://apps.apple.com/app/id6822027386',
      ]);
    });

    test('the Play Store app first, then its web page', () {
      expect(AppStorePage.urlsFor(TargetPlatform.android).map((u) => u.toString()), [
        'market://details?id=com.againgym.app',
        'https://play.google.com/store/apps/details?id=com.againgym.app',
      ]);
    });

    test('falls back to the web page when the store app does not open', () async {
      final tried = <Uri>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final opened = await AppStorePage.open(launch: (uri) async {
        tried.add(uri);
        if (uri.scheme == 'market') throw Exception('no Play Store');
        return true;
      });
      expect(opened, isTrue);
      expect(tried.map((u) => u.scheme), ['market', 'https']);
    });
  });
}

class _Throws implements UpdateSource {
  @override
  Future<UpdateFacts?> fetch() => Future.error(StateError('boom'));
}
