// The coach's review of a check-in (coach-4 T10): beside the one before it of
// the same link generation, photos by pose, weight and InBody with their
// change, in the coach's unit.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/coach/client_checkins_tab.dart' show ClientCheckinsTab, SharedPhotoTile;
import 'package:workout_tracker/screens/coach/coach_checkin_screen.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../../cloud/client_data_test.dart' show pushed;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

// Friday 6 November 2026, 7 pm.
final _now = DateTime(2026, 11, 6, 19);

/// Shared photos whose watch fails with [failure] while it is set.
class _FlakyPhotos extends FakeSharedPhotos {
  _FlakyPhotos({required super.links, required super.coachUid});

  Object? failure;

  @override
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId) =>
      failure != null ? Stream.error(failure!) : super.watch(clientUid, linkId);
}

/// Shared photos whose watch hasn't said anything yet.
class _SilentPhotos extends FakeSharedPhotos {
  _SilentPhotos({required super.links, required super.coachUid});

  final _never = StreamController<List<SharedPhoto>>.broadcast();

  @override
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId) => _never.stream;
}

/// The cells of photos whose shared record isn't known yet.
final _pending = find.byWidgetPredicate(
  (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(CoachCheckinScreen.pendingPhotoKey),
);

/// Mona, a client since [since] (1 Oct by default), with a profile.
Future<CoachRig> _rig(
  WidgetTester tester, {
  DateTime? since,
  Map<String, Object> prefs = const {},
  Size size = const Size(390, 1000),
  FakeSharedPhotos Function(FakeCoachLinks links, String? Function() coachUid)? sharedBuilder,
}) async {
  final r = await CoachRig.open(tester, size: size, prefs: prefs, sharedBuilder: sharedBuilder);
  await r.profiles.save(const PublicProfile(uid: 'mona', name: 'Mona'));
  await r.client('mona', since: since ?? DateTime(2026, 10, 1));
  await tester.pumpAndSettle();
  return r;
}

String _link(CoachRig r) => '${r.me}_mona';

/// Mona's check-in [id] at [at], as her phone pushed it.
void _checkin(
  CoachRig r,
  String id,
  DateTime at, {
  double? weightKg,
  Map<MeasurementKind, double> inbody = const {},
  String? note,
  List<String> photoIds = const [],
}) => r.app.remote.seed(
  'mona',
  'checkins',
  id,
  pushed(
    SyncEntity.checkin,
    Checkin(
      id: id,
      linkId: _link(r),
      submittedAt: at,
      weightKg: weightKg,
      inbody: inbody,
      note: note,
      photoIds: photoIds,
    ).toRow(),
  ),
);

void _share(CoachRig r, String id, PhotoPose pose, DateTime at, String checkinId) => r.shared.share(
  'mona',
  SharedPhoto(id: id, takenAt: at, pose: pose, checkinId: checkinId),
  linkId: _link(r),
);

Future<void> _open(WidgetTester tester, CoachRig r, String checkinId) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .pushNamed(AppRoutes.coachCheckin, arguments: {'linkId': _link(r), 'checkinId': checkinId});
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("front and side side by side with the previous check-in's", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      final oct30 = DateTime(2026, 10, 30, 9), nov6 = DateTime(2026, 11, 6, 9);
      _checkin(r, 'k1', oct30, photoIds: ['f1', 's1']);
      _checkin(r, 'k2', nov6, photoIds: ['f2', 's2', 'b2']);
      _share(r, 'f1', PhotoPose.front, oct30, 'k1');
      _share(r, 's1', PhotoPose.side, oct30, 'k1');
      _share(r, 'f2', PhotoPose.front, nov6, 'k2');
      _share(r, 's2', PhotoPose.side, nov6, 'k2');
      _share(r, 'b2', PhotoPose.back, nov6, 'k2');
      await _open(tester, r, 'k2');

      expect(find.byType(SharedPhotoTile), findsNWidgets(5));
      for (final pose in ['Front', 'Side']) {
        final before = find.text('$pose · Oct 30'), now = find.text('$pose · Nov 6');
        expect(before, findsOneWidget);
        expect(now, findsOneWidget);
        // On one row, the previous one first.
        expect(tester.getTopLeft(before).dy, tester.getTopLeft(now).dy);
        expect(tester.getTopLeft(before).dx, lessThan(tester.getTopLeft(now).dx));
      }
      expect(tester.getTopLeft(find.text('Front · Nov 6')).dy, lessThan(tester.getTopLeft(find.text('Side · Nov 6')).dy));
      // The previous check-in had no back photo.
      expect(find.text('Back · Nov 6'), findsOneWidget);
      expect(find.text('No back photo'), findsOneWidget);
      expect(tester.getTopLeft(find.text('No back photo')).dx, lessThan(tester.getTopLeft(find.text('Back · Nov 6')).dx));
      expect(find.text("This is Mona's first check-in."), findsNothing);
    });
  });

  // Coach-4 final review M3: a gallery photo picked into a later check-in
  // is re-tagged with that one's id and pose; the earlier review keeps it.
  testWidgets('a photo reused in a later check-in still shows in the earlier one', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      final oct30 = DateTime(2026, 10, 30, 9), nov6 = DateTime(2026, 11, 6, 9);
      _checkin(r, 'k1', oct30, photoIds: ['f1', 's1']);
      _checkin(r, 'k2', nov6, photoIds: ['s1', 'b2']);
      _share(r, 'f1', PhotoPose.front, oct30, 'k1');
      // s1 was k1's side photo; k2 took it as its front.
      _share(r, 's1', PhotoPose.front, oct30, 'k2');
      _share(r, 'b2', PhotoPose.back, nov6, 'k2');
      await _open(tester, r, 'k2');

      expect(find.byKey(const ValueKey('s1')), findsNWidgets(2), reason: "k2's front and k1's side");
      expect(find.byType(SharedPhotoTile), findsNWidgets(4));
      expect(find.text('No side photo'), findsOneWidget, reason: 'k2 has none; k1 has s1');
    });
  });

  testWidgets('weight shows "80.4 kg, −0.8 kg since Oct 30"', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _checkin(r, 'k1', DateTime(2026, 10, 30, 9), weightKg: 81.2);
      _checkin(r, 'k2', DateTime(2026, 11, 6, 9), weightKg: 80.4, note: 'Slept badly this week.');
      await _open(tester, r, 'k2');

      expect(find.byType(CoachCheckinScreen), findsOneWidget);
      expect(find.text('80.4 kg, −0.8 kg since Oct 30'), findsOneWidget);
      expect(find.text('Slept badly this week.'), findsOneWidget);
    });
  });

  testWidgets('body fat change shows', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _checkin(r, 'k1', DateTime(2026, 10, 30, 9), inbody: {MeasurementKind.bodyFat: 18.8});
      _checkin(
        r,
        'k2',
        DateTime(2026, 11, 6, 9),
        inbody: {MeasurementKind.bodyFat: 18.2, MeasurementKind.skeletalMuscle: 32.1},
      );
      await _open(tester, r, 'k2');

      expect(find.text('Body fat 18.2% (−0.6)'), findsOneWidget);
      // One the previous check-in hasn't: the value, no change.
      expect(find.text('Skeletal muscle 32.1 kg'), findsOneWidget);
    });
  });

  testWidgets('first check-in line', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _checkin(r, 'k1', DateTime(2026, 11, 6, 9), weightKg: 80.4);
      await _open(tester, r, 'k1');

      expect(find.text("This is Mona's first check-in."), findsOneWidget);
      expect(find.text('80.4 kg'), findsOneWidget);
    });
  });

  testWidgets('lb coach sees lb', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, prefs: {'settings.unit': 'lb'});
      _checkin(r, 'k1', DateTime(2026, 10, 30, 9), weightKg: 81.2);
      _checkin(r, 'k2', DateTime(2026, 11, 6, 9), weightKg: 80.4);
      await _open(tester, r, 'k2');

      // 80.4 kg is 177.25 lb (2.2046 lb a kg): 177.3 shown.
      expect(find.text('177.3 lb, −1.8 lb since Oct 30'), findsOneWidget);
    });
  });

  testWidgets('a check-in from the link\'s previous generation is not "the previous one"', (tester) async {
    await FakeClock(_now).run(() async {
      // The link was made again on 1 Nov: the 30 Oct check-in is of the one before.
      final r = await _rig(tester, since: DateTime(2026, 11, 1));
      _checkin(r, 'old', DateTime(2026, 10, 30, 9), weightKg: 81.2);
      _checkin(r, 'k2', DateTime(2026, 11, 6, 9), weightKg: 80.4);
      await _open(tester, r, 'k2');

      expect(find.text("This is Mona's first check-in."), findsOneWidget);
      expect(find.text('80.4 kg'), findsOneWidget);
      expect(find.textContaining('since'), findsNothing);

      // Nor can it be opened itself.
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await tester.pumpAndSettle();
      await _open(tester, r, 'old');
      expect(find.text("This check-in isn't available."), findsOneWidget);
    });
  });

  testWidgets('the route opens the screen for {linkId, checkinId}', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _checkin(r, 'k1', DateTime(2026, 11, 6, 9), weightKg: 80.4);
      expect(AppRoutes.table[AppRoutes.coachCheckin], isNotNull);
      await _open(tester, r, 'k1');

      final screen = tester.widget<CoachCheckinScreen>(find.byType(CoachCheckinScreen));
      expect(screen.checkinId, 'k1');
      expect(screen.client.link.id, _link(r));
      expect(screen.client.profile?.name, 'Mona');

      // One not there says so.
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await tester.pumpAndSettle();
      await _open(tester, r, 'nope');
      expect(find.text("This check-in isn't available."), findsOneWidget);
    });
  });

  group('fix round 1', () {
    testWidgets("photos whose records aren't known yet keep their rows", (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester, sharedBuilder: (links, uid) => _SilentPhotos(links: links, coachUid: uid));
        _checkin(r, 'k1', DateTime(2026, 10, 30, 9), photoIds: ['f1', 's1']);
        _checkin(r, 'k2', DateTime(2026, 11, 6, 9), photoIds: ['f2', 's2', 'b2']);
        await _open(tester, r, 'k2');

        expect(_pending, findsNWidgets(5));
        expect(find.byType(SharedPhotoTile), findsNothing);
        expect(find.text('No front photo'), findsNothing);
      });
    });

    testWidgets('a failed photo watch keeps the rows, says so under them, and recovers', (tester) async {
      await FakeClock(_now).run(() async {
        _FlakyPhotos? made;
        final r = await _rig(
          tester,
          sharedBuilder: (links, uid) => made = _FlakyPhotos(links: links, coachUid: uid)
            ..failure = const SyncRemoteException(SyncErrorKind.network, 'x'),
        );
        final oct30 = DateTime(2026, 10, 30, 9), nov6 = DateTime(2026, 11, 6, 9);
        _checkin(r, 'k1', oct30, photoIds: ['f1']);
        _checkin(r, 'k2', nov6, photoIds: ['f2'], weightKg: 80.4);
        await _open(tester, r, 'k2');

        expect(_pending, findsNWidgets(2));
        final line = find.text(ClientCheckinsTab.errorLine(made!.failure!));
        expect(line, findsOneWidget);
        expect(tester.getTopLeft(line).dy, greaterThan(tester.getBottomLeft(_pending.first).dy));
        expect(tester.getTopLeft(line).dy, lessThan(tester.getTopLeft(find.text('Weight')).dy));

        made!.failure = null;
        _share(r, 'f1', PhotoPose.front, oct30, 'k1');
        _share(r, 'f2', PhotoPose.front, nov6, 'k2');
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(_pending, findsNothing);
        expect(find.byType(SharedPhotoTile), findsNWidgets(2));
        expect(line, findsNothing);
      });
    });

    testWidgets("the oldest of a full read isn't called the first check-in", (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        // One more than a read brings: the oldest read has one before it.
        for (var i = 0; i <= ClientCheckinsTab.checkinLimit; i++) {
          _checkin(r, 'k$i', DateTime(2026, 10, 2).add(Duration(hours: 12 * i)), weightKg: 80);
        }
        await _open(tester, r, 'k1');
        expect(find.byType(CoachCheckinScreen), findsOneWidget);
        expect(find.text('80 kg'), findsOneWidget);
        expect(find.text("This is Mona's first check-in."), findsNothing);
      });
    });

    testWidgets('a read the rules refuse says so and is not tried again', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _checkin(r, 'k1', DateTime(2026, 11, 6, 9), weightKg: 80.4);
        r.app.remote.revokeAccess('mona');
        await _open(tester, r, 'k1');
        expect(find.text('You no longer coach this client.'), findsOneWidget);

        // Were it read again, the check-in would show now.
        r.app.remote.restoreAccess('mona');
        await tester.pump(const Duration(minutes: 10));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.text('80.4 kg'), findsNothing);
        expect(find.text('You no longer coach this client.'), findsOneWidget);
      });
    });

    testWidgets('an offline read is tried again', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _checkin(r, 'k1', DateTime(2026, 11, 6, 9), weightKg: 80.4);
        r.app.remote.offline = true;
        await _open(tester, r, 'k1');
        expect(find.text("You're offline. Connect and try again."), findsOneWidget);

        r.app.remote.offline = false;
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('80.4 kg'), findsOneWidget);
      });
    });

    testWidgets('Arabic at text scale 2.0 on 320×568: the note can be scrolled to', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      addTearDown(L10n.reset);
      await FakeClock(_now).run(() async {
        final r = await _rig(
          tester,
          size: const Size(320, 568),
          prefs: {SettingsController.languageKey: 'arabic'},
        );
        expect(L10n.isArabic, isTrue);
        final oct30 = DateTime(2026, 10, 30, 9), nov6 = DateTime(2026, 11, 6, 9);
        _checkin(r, 'k1', oct30, weightKg: 81.2, inbody: {MeasurementKind.bodyFat: 18.8}, photoIds: ['f1', 's1']);
        _checkin(
          r,
          'k2',
          nov6,
          weightKg: 80.4,
          inbody: {MeasurementKind.bodyFat: 18.2, MeasurementKind.skeletalMuscle: 32.1, MeasurementKind.bmr: 1650},
          photoIds: ['f2', 's2', 'b2'],
          note: 'نمت قليلًا هذا الأسبوع لكن التمارين كانت جيدة.',
        );
        _share(r, 'f1', PhotoPose.front, oct30, 'k1');
        _share(r, 's1', PhotoPose.side, oct30, 'k1');
        _share(r, 'f2', PhotoPose.front, nov6, 'k2');
        _share(r, 's2', PhotoPose.side, nov6, 'k2');
        _share(r, 'b2', PhotoPose.back, nov6, 'k2');
        await _open(tester, r, 'k2');
        expect(tester.takeException(), isNull);

        final note = find.text('نمت قليلًا هذا الأسبوع لكن التمارين كانت جيدة.');
        await tester.scrollUntilVisible(note, 200, scrollable: find.byType(Scrollable).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final box = tester.getRect(note);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(box.bottom, lessThanOrEqualTo(568));
        expect(find.text(tr('Note')), findsOneWidget);
      });
    });
  });
}
