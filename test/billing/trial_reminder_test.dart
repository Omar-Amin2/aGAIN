import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/trial_reminder.dart';

/// The notifications plugin: what is pending, by id.
class FakeTrialNotifications implements TrialReminderNotifications {
  final pending = <int, ({DateTime at, String title, String body})>{};
  final log = <String>[];
  Object? failWith;

  @override
  Future<void> schedule({required int id, required DateTime at, required String title, required String body}) async {
    log.add('schedule $at');
    if (failWith case final e?) throw e;
    pending[id] = (at: at, title: title, body: body);
  }

  @override
  Future<void> cancel(int id) async {
    log.add('cancel');
    if (failWith case final e?) throw e;
    pending.remove(id);
  }
}

void main() {
  // Monday 12 Oct 2026, noon; a 7-day trial bought now ends Monday 19th.
  final now = DateTime(2026, 10, 12, 12);

  StoreEntitlement trial({
    required DateTime ends,
    bool renews = true,
    bool isTrial = true,
    String? customer,
    BillingStore? boughtIn,
  }) => StoreEntitlement(
    source: ProSource.subscription,
    verifiedAt: now,
    expiresAt: ends,
    willRenew: renews,
    trial: isTrial,
    customerId: customer,
    plan: ProPlan.yearly,
    boughtIn: boughtIn,
  );

  group('when', () {
    DateTime? at(DateTime ends, {bool renews = true}) => TrialReminder.timeFor(trial(ends: ends, renews: renews), now: now);

    test('two days before the trial ends, in the daytime', () {
      expect(at(DateTime(2026, 10, 19, 15)), DateTime(2026, 10, 17, 15));
      // 9:00 two days before is early: 10:00 that day.
      expect(at(DateTime(2026, 10, 19, 9)), DateTime(2026, 10, 17, 10));
      // 23:30 is late: 10:00 the next morning, still a day and a half ahead.
      expect(at(DateTime(2026, 10, 19, 23, 30)), DateTime(2026, 10, 18, 10));
    });

    test('always more than the App Store\'s 24 hours before the end', () {
      for (var minutes = 0; minutes < 24 * 60; minutes += 17) {
        final ends = DateTime(2026, 10, 19).add(Duration(minutes: minutes));
        final gap = ends.difference(at(ends)!);
        expect(gap, greaterThanOrEqualTo(const Duration(hours: 36)), reason: '$ends');
        expect(gap, lessThanOrEqualTo(const Duration(hours: 48)), reason: '$ends');
        expect(at(ends)!.hour, inInclusiveRange(TrialReminder.firstHour, TrialReminder.lastHour - 1));
      }
    });

    test('a trial beside a lifetime bought during it still charges, so it counts', () {
      final life = StoreEntitlement(
        source: ProSource.lifetime,
        verifiedAt: now,
        renewingBeside: (endsAt: DateTime(2026, 10, 19, 15), trial: true, boughtIn: null),
      );
      expect(TrialReminder.timeFor(life, now: now), DateTime(2026, 10, 17, 15));
    });

    test('only for a trial that will renew, and never in the past', () {
      expect(at(DateTime(2026, 10, 19, 15), renews: false), isNull, reason: 'cancelled: nothing will be charged');
      expect(
        TrialReminder.timeFor(trial(ends: DateTime(2026, 10, 19, 15), isTrial: false), now: now),
        isNull,
        reason: 'a paid subscription renews as the store says',
      );
      expect(at(DateTime(2026, 10, 13, 15)), isNull, reason: 'learnt of it too late');
      expect(
        TrialReminder.timeFor(StoreEntitlement(source: ProSource.lifetime, verifiedAt: now), now: now),
        isNull,
      );
      expect(TrialReminder.timeFor(null, now: now), isNull);
    });
  });

  group('follows the store', () {
    late FakeTrialNotifications notifications;
    late TrialReminder reminder;

    setUp(() {
      notifications = FakeTrialNotifications();
      reminder = TrialReminder(notifications, clock: () => now);
    });

    test('one reminder, naming the weekday the trial ends, and true even if cancelled meanwhile', () async {
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15)));
      final shown = notifications.pending[TrialReminder.id]!;
      expect(shown.at, DateTime(2026, 10, 17, 15));
      expect(shown.title, 'Your Pro free trial ends on Monday');
      expect(shown.body, startsWith("If you don't cancel"));
      expect(shown.body, isNot(contains(r'$')), reason: 'no amount in it');

      // The same answer again (a refresh, a relaunch's cache) changes nothing.
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15)));
      expect(notifications.log, ['schedule ${DateTime(2026, 10, 17, 15)}']);
    });

    test('cancelled in the store: taken down; a moved end moves it', () async {
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15)));
      await reminder.follow(trial(ends: DateTime(2026, 10, 20, 15)));
      expect(notifications.pending[TrialReminder.id]!.at, DateTime(2026, 10, 18, 15));
      await reminder.follow(trial(ends: DateTime(2026, 10, 20, 15), renews: false));
      expect(notifications.pending, isEmpty);
      // No answer at all, and no trial known: nothing either.
      await reminder.follow(null);
      expect(notifications.pending, isEmpty);
    });

    // The trial is billed to the phone's store account whatever the app's
    // account: a sign-out's cleared cache and a guest's new customer leave
    // it on, across launches; its own customer's word takes it down.
    test("only the trial's own customer takes it down, across launches too", () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      StoreEntitlement none(String customer) => StoreEntitlement.none(verifiedAt: now, customerId: customer);
      reminder = TrialReminder(notifications, clock: () => now, prefs: prefs);
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15), customer: 'uid-1'));
      await reminder.follow(null);
      await reminder.follow(none(r'$RCAnonymousID:2'));
      expect(notifications.pending, hasLength(1));

      final relaunched = TrialReminder(notifications, clock: () => now, prefs: prefs);
      await relaunched.follow(null);
      await relaunched.follow(none(r'$RCAnonymousID:2'));
      expect(notifications.pending, hasLength(1));
      await relaunched.follow(none('uid-1'));
      expect(notifications.pending, isEmpty, reason: 'cancelled in the store, signed in again');
      expect(prefs.getString(TrialReminder.kTrial), isNull);
    });

    // Kept for another customer, it can't send the lifter to Settings › Pro:
    // signed out or in another account, the free Pro screen shows no trial
    // and no Manage. It names the store that bills the trial, on the next
    // launch too, and its own customer's word brings Settings › Pro back.
    test('kept after a sign-out, it names the store that bills the trial', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final mine = trial(ends: DateTime(2026, 10, 19, 15), customer: 'uid-1', boughtIn: BillingStore.appStore);
      String body() => notifications.pending[TrialReminder.id]!.body;
      reminder = TrialReminder(notifications, clock: () => now, prefs: prefs);
      await reminder.follow(mine);
      expect(body(), endsWith('You can see or change it in Settings, under Pro.'));

      await reminder.follow(null);
      final kept = notifications.pending[TrialReminder.id]!;
      expect((kept.at, kept.title), (DateTime(2026, 10, 17, 15), 'Your Pro free trial ends on Monday'));
      expect(kept.body, endsWith('You can see or change it in the App Store.'));
      expect(kept.body, isNot(contains('Settings')));

      // An earlier run's sign-out that couldn't reach the phone: set right.
      notifications.pending[TrialReminder.id] = (at: kept.at, title: kept.title, body: 'Settings, under Pro.');
      final relaunched = TrialReminder(notifications, clock: () => now, prefs: prefs);
      await relaunched.follow(StoreEntitlement.none(verifiedAt: now, customerId: r'$RCAnonymousID:2'));
      expect(body(), endsWith('You can see or change it in the App Store.'), reason: 'the next launch, as a guest');

      await relaunched.follow(mine);
      expect(body(), endsWith('You can see or change it in Settings, under Pro.'), reason: 'signed in again');
    });

    test("a run's first word always reaches the phone, so an earlier run's reminder is set right", () async {
      notifications.pending[TrialReminder.id] = (at: DateTime(2026, 10, 17, 15), title: 'old', body: 'old');
      await reminder.follow(null);
      expect(notifications.pending, isEmpty);
    });

    test('notifications unavailable: no crash, and the next answer tries again', () async {
      notifications.failWith = StateError('no plugin');
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15)));
      expect(notifications.pending, isEmpty);
      notifications.failWith = null;
      await reminder.follow(trial(ends: DateTime(2026, 10, 19, 15)));
      expect(notifications.pending, hasLength(1));
    });
  });
}
