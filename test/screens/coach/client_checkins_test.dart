// The Check-ins tab of a client's page (coach-4 T8): asking, the weekly
// repeat (whose clock it is, Ruling R8), the requests of this link, and the
// photos the client shares.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/state/coach_streams.dart' show ClientSummary;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/coach/ask_checkin_sheet.dart'
    show AskCheckinSheet, weekdayName;
import 'package:workout_tracker/screens/coach/client_checkins_tab.dart' show ClientCheckinsTab;
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../../cloud/client_data_test.dart' show checkinDoc;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

// Wednesday 4 November 2026, 7 pm.
final _now = DateTime(2026, 11, 4, 19);

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// The server, remembering what the sheet sent for a repeat.
class _SpyApi extends FakeCoachApi {
  _SpyApi({
    required super.links,
    required super.profiles,
    required super.uid,
    super.maxClients,
  });

  final repeats = <({int weekday, int minute, String tz})>[];

  @override
  Future<({String? id, CheckinRepeatInfo? repeat})> requestCheckin(
    String clientUid, {
    Set<CheckinPart> parts = const {},
    bool now = false,
    ({int weekday, int minute, String tz})? repeat,
    bool stopRepeat = false,
  }) {
    if (repeat != null) repeats.add(repeat);
    return super.requestCheckin(
      clientUid,
      parts: parts,
      now: now,
      repeat: repeat,
      stopRepeat: stopRepeat,
    );
  }
}

Future<CoachRig> _rig(
  WidgetTester tester, {
  Size size = const Size(390, 1000),
  Map<String, Object> prefs = const {},
  String? tz = 'Africa/Cairo',
  FakeCoachApi Function({
    required FakeCoachLinks links,
    required FakePublicProfiles profiles,
    required String? Function() uid,
    int maxClients,
  })?
  apiBuilder,
  FakeSharedPhotos Function(FakeCoachLinks links, String? Function() coachUid)?
  sharedBuilder,
}) async {
  final r = await CoachRig.open(
    tester,
    size: size,
    prefs: prefs,
    apiBuilder: apiBuilder,
    sharedBuilder: sharedBuilder,
  );
  await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona', tz: tz));
  await r.client('mona');
  return r;
}

String _link(CoachRig r) => '${r.me}_mona';

Future<void> _open(WidgetTester tester, {String tab = 'Check-ins'}) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .pushNamed(AppRoutes.clients);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mona'));
  await tester.pumpAndSettle();
  // A small phone scrolls the tabs: to it first, as a person would.
  await tester.ensureVisible(find.widgetWithText(Tab, tab));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, tab));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final f = find.text(text);
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

PendingCheckin _request(
  CoachRig r,
  String id, {
  DateTime? at,
  Set<CheckinPart> parts = const {CheckinPart.weight},
  String status = 'open',
  String? checkinId,
}) => PendingCheckin(
  id: id,
  linkId: _link(r),
  coachName: 'Karim',
  parts: parts,
  createdAt: at ?? DateTime(2026, 11, 4, 9),
  dueAt: at ?? DateTime(2026, 11, 4, 9),
  status: status,
  checkinId: checkinId,
);

/// Mona's check-in [id] at [at], of the link [link] (the coach's, by default).
void _checkin(CoachRig r, String id, DateTime at, {String? link}) =>
    r.app.remote.seed(
      'mona',
      'checkins',
      id,
      checkinDoc(id, at.millisecondsSinceEpoch, link: link ?? _link(r)),
    );

void _repeat(
  CoachRig r, {
  int weekday = 5,
  int minute = 1080,
  String tz = 'Africa/Cairo',
}) {
  final link = r.links[_link(r)]!;
  r.links.put(
    link.copyWith(
      checkinRepeat: CheckinRepeatInfo(
        parts: const {CheckinPart.photos, CheckinPart.weight},
        weekday: weekday,
        minute: minute,
        tz: tz,
        nextAt: DateTime.utc(2026, 11, 6, 16),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'Ask now with photos and weight calls requestCheckin(parts: {photos, weight}, now: true)',
    (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        await _open(tester);
        expect(find.text('Waiting'), findsNothing);

        await _tap(tester, 'Ask for a check-in');
        // Photos and Weight start on.
        bool on(String title) => tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
            .value;
        expect(on('InBody'), isFalse);
        expect(on('Photos: front, side and back'), isTrue);
        expect(on('Weight'), isTrue);
        expect(on('Note'), isFalse);
        await _tap(tester, 'Ask now');

        expect(r.api.checkinCalls, hasLength(1));
        final call = r.api.checkinCalls.single;
        expect(call.clientUid, 'mona');
        expect(call.parts, {CheckinPart.photos, CheckinPart.weight});
        expect(call.now, isTrue);
        // The sheet is gone, and the request is listed, waiting.
        expect(find.text('Ask now'), findsNothing);
        expect(find.text('Asked Nov 4: Photos, Weight'), findsOneWidget);
        expect(find.text('Waiting'), findsOneWidget);
      });
    },
  );

  testWidgets('with nothing switched on, neither button can be used', (
    tester,
  ) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      await _open(tester);
      await _tap(tester, 'Ask for a check-in');
      await _tap(tester, 'Photos: front, side and back');
      await _tap(tester, 'Weight');
      await tester.tap(find.text('Ask now'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(r.api.checkinCalls, isEmpty);
      expect(find.text('Ask now'), findsOneWidget);
    });
  });

  group('the repeat', () {
    testWidgets(
      "the sheet's repeat sends weekday 5 minute 1080 in Mona's zone",
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester, apiBuilder: _SpyApi.new);
          await _open(tester);
          await _tap(tester, 'Ask for a check-in');

          // Wednesday by default; the evening time is the default too.
          expect(find.text('6:00 PM'), findsOneWidget);
          expect(find.text("in Mona's time (Africa/Cairo)"), findsOneWidget);
          await _tap(tester, 'Fri');
          await _tap(tester, 'Repeat');

          final spy = r.api as _SpyApi;
          expect(spy.repeats.single, (
            weekday: 5,
            minute: 1080,
            tz: 'Africa/Cairo',
          ));
          expect(
            find.text('Repeat every week'),
            findsNothing,
            reason: 'the sheet closed',
          );
          expect(find.text('Every Friday at 6:00 PM'), findsOneWidget);
        });
      },
    );

    testWidgets('the time comes from the time picker', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester, apiBuilder: _SpyApi.new);
        await _open(tester);
        await _tap(tester, 'Ask for a check-in');
        await _tap(tester, '6:00 PM');
        // Type it: 7:30.
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '7');
        await tester.enterText(fields.at(1), '30');
        await tester.tap(find.text('AM'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('7:30 AM'), findsOneWidget);

        await _tap(tester, 'Repeat');
        expect((r.api as _SpyApi).repeats.single, (
          weekday: 3,
          minute: 450,
          tz: 'Africa/Cairo',
        ));
      });
    });

    testWidgets(
      'a repeat shows "Every Friday at 6:00 PM" and Stop calls requestCheckin(stopRepeat: true) and clears it',
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester);
          _repeat(r);
          await _open(tester);

          expect(find.text('Every Friday at 6:00 PM'), findsOneWidget);
          expect(find.text("in Mona's time (Africa/Cairo)"), findsOneWidget);
          await _tap(tester, 'Stop');
          // Asked first: nothing is stopped until the coach says so.
          expect(find.text('Stop the weekly check-in?'), findsOneWidget);
          expect(r.api.checkinCalls, isEmpty);
          await _tap(tester, 'Stop asking');

          expect(r.api.checkinCalls.single.stop, isTrue);
          expect(r.links[_link(r)]!.checkinRepeat, isNull);
          expect(find.textContaining('Every Friday'), findsNothing);
          expect(find.text('Stop'), findsNothing);
        });
      },
    );

    testWidgets('Stop failing offline keeps the repeat and says so', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _repeat(r);
        await _open(tester);
        r.api.offline = true;
        await _tap(tester, 'Stop');
        await _tap(tester, 'Stop asking');

        expect(find.text('Every Friday at 6:00 PM'), findsOneWidget);
        expect(
          find.text("You're offline. Connect and try again."),
          findsOneWidget,
        );
      });
    });

    testWidgets(
      "with the client's zone unknown the time is \"your time\", in the phone's zone (R8)",
      (tester) async {
        await FakeClock(_now).run(() async {
          final messenger = tester.binding.defaultBinaryMessenger;
          const channel = MethodChannel('flutter_timezone');
          messenger.setMockMethodCallHandler(
            channel,
            (_) async => 'Europe/Berlin',
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final r = await _rig(tester, tz: null, apiBuilder: _SpyApi.new);
          await _open(tester);

          await _tap(tester, 'Ask for a check-in');
          expect(find.text('in your time (Europe/Berlin)'), findsOneWidget);
          expect(find.textContaining("Mona's time"), findsNothing);
          await _tap(tester, 'Repeat');
          // The coach's zone goes up, and the server uses it (no profile zone).
          expect((r.api as _SpyApi).repeats.single, (
            weekday: 3,
            minute: 1080,
            tz: 'Europe/Berlin',
          ));

          // What is running says whose clock it is.
          expect(find.text('Every Wednesday at 6:00 PM'), findsOneWidget);
          expect(find.text('in your time (Europe/Berlin)'), findsOneWidget);
          expect(find.textContaining("Mona's time"), findsNothing);
        });
      },
    );

    testWidgets(
      "with the client's zone known a running repeat reads in their time",
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester, tz: 'America/New_York');
          _repeat(r, tz: 'America/New_York');
          await _open(tester);
          expect(
            find.text("in Mona's time (America/New_York)"),
            findsOneWidget,
          );
          expect(find.textContaining('your time'), findsNothing);
        });
      },
    );
  });

  group('the requests', () {
    testWidgets('are listed newest first, with what became of each', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _checkin(r, 'k1', DateTime(2026, 11, 3, 20));
        r.requests
          ..put(
            'mona',
            _request(
              r,
              'a',
              at: DateTime(2026, 11, 3, 12),
              status: 'answered',
              checkinId: 'k1',
            ),
          )
          ..put(
            'mona',
            _request(
              r,
              'b',
              at: DateTime(2026, 11, 3, 18),
              status: 'replaced',
              parts: {CheckinPart.note},
            ),
          )
          ..put(
            'mona',
            _request(
              r,
              'c',
              at: DateTime(2026, 11, 4, 9),
              parts: {CheckinPart.photos, CheckinPart.weight},
            ),
          );
        await _open(tester);

        expect(find.text('Asked Nov 4: Photos, Weight'), findsOneWidget);
        expect(find.text('Waiting'), findsOneWidget);
        expect(find.text('Asked Nov 3: Note'), findsOneWidget);
        expect(find.text('Replaced'), findsOneWidget);
        expect(find.text('Asked Nov 3: Weight'), findsOneWidget);
        expect(find.text('Answered Nov 3'), findsOneWidget);
        final newest = tester
            .getTopLeft(find.text('Asked Nov 4: Photos, Weight'))
            .dy;
        final oldest = tester.getTopLeft(find.text('Asked Nov 3: Weight')).dy;
        expect(newest, lessThan(oldest));
      });
    });

    testWidgets('a request answered after the tab opened shows its answer', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        r.requests.put('mona', _request(r, 'a'));
        await _open(tester);
        expect(find.text('Waiting'), findsOneWidget);

        _checkin(r, 'k1', DateTime(2026, 11, 4, 12));
        r.requests.answer('a', 'k1');
        await tester.pumpAndSettle();
        expect(find.text('Waiting'), findsNothing);
        expect(find.text('Answered Nov 4'), findsOneWidget);
      });
    });

    testWidgets(
      'a waiting request shows Waiting; tapping an answered one pushes /coach/checkin with {linkId: c1_u1, checkinId}',
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester);
          // Task 10 builds the screen: this stands in for it and records the push.
          RouteSettings? pushed;
          final before = AppRoutes.table[AppRoutes.coachCheckin];
          AppRoutes.table[AppRoutes.coachCheckin] = (context) {
            pushed = ModalRoute.of(context)!.settings;
            return const Scaffold(body: Text('check-in screen'));
          };
          addTearDown(() {
            if (before == null) {
              AppRoutes.table.remove(AppRoutes.coachCheckin);
            } else {
              AppRoutes.table[AppRoutes.coachCheckin] = before;
            }
          });
          _checkin(r, 'k1', DateTime(2026, 11, 3, 20));
          r.requests
            ..put(
              'mona',
              _request(
                r,
                'a',
                at: DateTime(2026, 11, 3, 12),
                status: 'answered',
                checkinId: 'k1',
              ),
            )
            ..put('mona', _request(r, 'c', at: DateTime(2026, 11, 4, 9)));
          await _open(tester);

          await tester.tap(find.text('Waiting'));
          await tester.pumpAndSettle();
          expect(
            pushed,
            isNull,
            reason: 'a waiting request has nothing to open',
          );

          await _tap(tester, 'Answered Nov 3');
          expect(pushed?.name, AppRoutes.coachCheckin);
          expect(pushed?.arguments, {'linkId': _link(r), 'checkinId': 'k1'});
          expect(AppRoutes.coachCheckin, '/coach/checkin');
          expect(find.text('check-in screen'), findsOneWidget);
        });
      },
    );

    testWidgets(
      "a check-in from before the link was re-made isn't listed, nor can it be opened",
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester);
          RouteSettings? pushed;
          final before = AppRoutes.table[AppRoutes.coachCheckin];
          AppRoutes.table[AppRoutes.coachCheckin] = (context) {
            pushed = ModalRoute.of(context)!.settings;
            return const Scaffold(body: Text('check-in screen'));
          };
          addTearDown(() {
            if (before == null) {
              AppRoutes.table.remove(AppRoutes.coachCheckin);
            } else {
              AppRoutes.table[AppRoutes.coachCheckin] = before;
            }
          });
          // Answered on 20 Oct, a generation of the link before this one; and a
          // request from then too.
          _checkin(r, 'old', DateTime(2026, 10, 20, 20));
          r.requests
            ..put(
              'mona',
              _request(
                r,
                'a',
                at: DateTime(2026, 11, 3, 12),
                status: 'answered',
                checkinId: 'old',
              ),
            )
            ..put(
              'mona',
              _request(r, 'ancient', at: DateTime(2026, 10, 20, 9)),
            );
          await _open(tester);

          expect(find.text('Asked Oct 20: Weight'), findsNothing);
          expect(find.textContaining('Oct 20'), findsNothing);
          expect(
            find.text('Answered'),
            findsOneWidget,
            reason: 'no date from a check-in that isn\'t this link\'s',
          );
          await tester.tap(find.text('Answered'));
          await tester.pumpAndSettle();
          expect(pushed, isNull);
        });
      },
    );

    testWidgets(
      "reads the check-ins as the rules allow: by link, from the link's start",
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester);
          _checkin(r, 'k1', DateTime(2026, 11, 3, 20));
          r.requests.put(
            'mona',
            _request(r, 'a', status: 'answered', checkinId: 'k1'),
          );
          final reads = r.app.remote.queries;
          await _open(tester);
          // One query on checkins, which FakeClientData allows only in that form.
          expect(r.app.remote.queriesBy['checkins'], 1);
          expect(r.app.remote.queries, greaterThan(reads));
          expect(find.text('Answered Nov 3'), findsOneWidget);
        });
      },
    );
  });

  group('shared photos', () {
    testWidgets('show; none: "Mona hasn\'t shared any photos."', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        await _open(tester);
        expect(find.text('Shared photos'), findsOneWidget);
        expect(find.text("Mona hasn't shared any photos."), findsOneWidget);

        r.shared
          ..share(
            'mona',
            SharedPhoto(
              id: 'p1',
              takenAt: DateTime(2026, 11, 3),
              pose: PhotoPose.front,
            ),
            linkId: _link(r),
            bytes: _png,
          )
          ..share(
            'mona',
            SharedPhoto(id: 'p2', takenAt: DateTime(2026, 11, 2)),
            linkId: _link(r),
            bytes: _png,
          );
        await tester.pumpAndSettle();
        expect(find.text("Mona hasn't shared any photos."), findsNothing);
        expect(find.byType(Image), findsNWidgets(2));
        expect(find.text('Front · Nov 3'), findsOneWidget);
        expect(find.text('Nov 2'), findsOneWidget);
      });
    });

    testWidgets(
      'a photo the client unshares leaves the grid without a reload',
      (tester) async {
        await FakeClock(_now).run(() async {
          final r = await _rig(tester);
          r.shared
            ..share(
              'mona',
              SharedPhoto(id: 'p1', takenAt: DateTime(2026, 11, 3)),
              linkId: _link(r),
              bytes: _png,
            )
            ..share(
              'mona',
              SharedPhoto(id: 'p2', takenAt: DateTime(2026, 11, 2)),
              linkId: _link(r),
              bytes: _png,
            );
          await _open(tester);
          expect(find.byType(Image), findsNWidgets(2));

          r.shared.unshare('p1');
          await tester.pumpAndSettle();
          expect(find.byType(Image), findsOneWidget);
          expect(find.text('Nov 3'), findsNothing);
          expect(
            r.shared.cached,
            1,
            reason: 'its image left the memory cache with it',
          );

          r.shared.unshare('p2');
          await tester.pumpAndSettle();
          expect(find.text("Mona hasn't shared any photos."), findsOneWidget);
        });
      },
    );
  });

  testWidgets('offline Ask keeps the sheet with the offline line', (
    tester,
  ) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      await _open(tester);
      await _tap(tester, 'Ask for a check-in');
      r.api.offline = true;
      await _tap(tester, 'Ask now');

      expect(find.text('Ask now'), findsOneWidget, reason: 'the sheet stays');
      expect(
        find.text("You're offline. Connect and try again."),
        findsOneWidget,
      );
      expect(r.api.checkinCalls, isEmpty);
      // Back online, the same sheet asks.
      r.api.offline = false;
      await _tap(tester, 'Ask now');
      expect(r.api.checkinCalls, hasLength(1));
      expect(find.text('Ask now'), findsNothing);
    });
  });

  group('failures recover', () {
    testWidgets('a failed check-in read is tried again, and on resume', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _checkin(r, 'k1', DateTime(2026, 11, 3, 20));
        r.requests.put(
          'mona',
          _request(r, 'a', status: 'answered', checkinId: 'k1'),
        );
        r.app.remote.offline = true;
        await _open(tester);
        expect(
          find.text('Answered'),
          findsOneWidget,
          reason: 'the read failed: no date yet',
        );
        // Said, with a way to read again now.
        expect(find.text("You're offline. Connect and try again."), findsOneWidget);
        expect(find.byKey(ClientCheckinsTab.readAgainKey), findsOneWidget);

        r.app.remote.offline = false;
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('Answered Nov 3'), findsOneWidget);
        expect(find.text("You're offline. Connect and try again."), findsNothing);
      });
    });

    testWidgets('Try again after a failed check-in read reads at once', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        _checkin(r, 'k1', DateTime(2026, 11, 3, 20));
        r.requests.put(
          'mona',
          _request(r, 'a', status: 'answered', checkinId: 'k1'),
        );
        r.app.remote.offline = true;
        await _open(tester);
        expect(find.text("You're offline. Connect and try again."), findsOneWidget);

        r.app.remote.offline = false;
        await tester.tap(find.byKey(ClientCheckinsTab.readAgainKey));
        await tester.pumpAndSettle();
        expect(find.text('Answered Nov 3'), findsOneWidget);
        expect(find.text("You're offline. Connect and try again."), findsNothing);
      });
    });

    testWidgets('a requests stream that ended is listened to again', (
      tester,
    ) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        r.requests.put('mona', _request(r, 'a'));
        await _open(tester);
        expect(find.text('Waiting'), findsOneWidget);
        // This tab's, and Home's card's watch of the coach's own requests.
        final listening = r.requests.listeners;

        r.requests.failWatchers(StateError('gone'), terminal: true);
        await tester.pump();
        r.requests.put(
          'mona',
          _request(
            r,
            'b',
            at: DateTime(2026, 11, 4, 12),
            parts: {CheckinPart.note},
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('Asked Nov 4: Note'), findsOneWidget);
        expect(r.requests.listeners, listening, reason: 'each listened to again, once');
      });
    });

    testWidgets(
      "a photos stream refused by the rules doesn't say offline; it recovers",
      (tester) async {
        await FakeClock(_now).run(() async {
          _FlakyPhotos? made;
          final r = await _rig(
            tester,
            sharedBuilder: (links, uid) =>
                made = _FlakyPhotos(links: links, coachUid: uid)
                  ..failure = const SyncRemoteException(
                    SyncErrorKind.permissionDenied,
                    'x',
                  ),
          );
          final flaky = made!;
          await _open(tester);
          expect(find.text('You no longer coach this client.'), findsOneWidget);
          expect(
            find.text("You're offline. Connect and try again."),
            findsNothing,
          );

          flaky.failure = const SyncRemoteException(SyncErrorKind.network, 'x');
          await tester.pump(const Duration(seconds: 3));
          expect(
            find.text("You're offline. Connect and try again."),
            findsOneWidget,
          );

          flaky.failure = null;
          r.shared.share(
            'mona',
            SharedPhoto(id: 'p1', takenAt: DateTime(2026, 11, 3)),
            linkId: _link(r),
            bytes: _png,
          );
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(find.byType(Image), findsOneWidget);
        });
      },
    );
  });

  testWidgets(
    "a profile zone the server would refuse is unknown: the phone's zone, \"your time\"",
    (tester) async {
      await FakeClock(_now).run(() async {
        final messenger = tester.binding.defaultBinaryMessenger;
        const channel = MethodChannel('flutter_timezone');
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => 'Europe/Berlin',
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        // The fake profile store refuses such a zone, as the rules do, so the
        // sheet is shown on a profile as an older or odd client might have left it.
        final links = FakeCoachLinks();
        final link = CoachLink(
          id: 'coach-1_mona',
          coachUid: 'coach-1',
          clientUid: 'mona',
          active: true,
          shareBody: false,
          createdAt: DateTime(2026, 11, 3),
        );
        links.put(link);
        final api = _SpyApi(
          links: links,
          profiles: FakePublicProfiles(),
          uid: () => 'coach-1',
        );
        await tester.pumpWidget(
          MultiProvider(
            providers: [Provider<CoachApi>.value(value: api)],
            child: MaterialApp(
              home: Scaffold(
                body: AskCheckinSheet(
                  client: ClientSummary(
                    link,
                    const PublicProfile(
                      uid: 'mona',
                      name: 'Mona',
                      tz: 'Not a zone!',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('in your time (Europe/Berlin)'), findsOneWidget);
        expect(find.textContaining("Mona's time"), findsNothing);
        await tester.tap(find.text('Repeat'));
        await tester.pumpAndSettle();
        expect(api.repeats.single.tz, 'Europe/Berlin');
      });
    },
  );

  testWidgets("tab: 'checkins' opens on the tab", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushNamed(
            AppRoutes.coachClient,
            arguments: {'linkId': _link(r), 'tab': 'checkins'},
          );
      await tester.pumpAndSettle();
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.text('Ask for a check-in'), findsOneWidget);
      expect(find.text('Shared photos'), findsOneWidget);
    });
  });

  testWidgets('the tab sits between Body and Plan', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushNamed(AppRoutes.clients);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      double x(String t) => tester.getTopLeft(find.widgetWithText(Tab, t)).dx;
      expect(x('Body'), lessThan(x('Check-ins')));
      expect(x('Check-ins'), lessThan(x('Plan')));
    });
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: Ask now reachable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await FakeClock(_now).run(() async {
      final r = await _rig(
        tester,
        size: const Size(320, 568),
        prefs: {SettingsController.languageKey: 'arabic'},
      );
      r.requests.put(
        'mona',
        _request(r, 'c', parts: {CheckinPart.photos, CheckinPart.weight}),
      );
      _repeat(r);
      r.shared.share(
        'mona',
        SharedPhoto(
          id: 'p1',
          takenAt: DateTime(2026, 11, 3),
          pose: PhotoPose.side,
        ),
        linkId: _link(r),
        bytes: _png,
      );
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushNamed(AppRoutes.clients);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      final tab = find.widgetWithText(Tab, tr('Check-ins'));
      await tester.ensureVisible(tab);
      await tester.pumpAndSettle();
      await tester.tap(tab);
      await tester.pumpAndSettle();

      expect(L10n.isArabic, isTrue);
      expect(tr('Check-ins'), 'المتابعات');
      expect(tester.takeException(), isNull);
      final ask = find.text(tr('Ask for a check-in'));
      await tester.ensureVisible(ask);
      await tester.pumpAndSettle();
      await tester.tap(ask);
      await tester.pumpAndSettle();

      for (final f in [
        find.text(weekdayName(5, short: true)),
        find.text(tr('Repeat')),
      ]) {
        expect(f, findsOneWidget);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }
      expect(r.api.checkinCalls.single.stop, isFalse);
      expect(tester.takeException(), isNull);
      // Repeat closed the sheet: open it again for Ask now.
      await tester.tap(find.text(tr('Ask for a check-in')));
      await tester.pumpAndSettle();
      final now = find.text(tr('Ask now'));
      expect(now, findsOneWidget);
      await tester.ensureVisible(now);
      await tester.pumpAndSettle();
      final box = tester.getRect(now);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.bottom, lessThanOrEqualTo(568));
      expect(tester.takeException(), isNull);
      await tester.tap(now);
      await tester.pumpAndSettle();
      expect(r.api.checkinCalls.last.now, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('no requests yet: a line says so', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester);
      expect(find.text("You haven't asked Mona for a check-in yet."), findsOneWidget);
    });
  });

  testWidgets('Stop, then Cancel, keeps the weekly repeat', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _repeat(r);
      await _open(tester);
      await _tap(tester, 'Stop');
      await _tap(tester, 'Cancel');

      expect(r.api.checkinCalls, isEmpty);
      expect(r.links[_link(r)]!.checkinRepeat, isNotNull);
      expect(find.text('Every Friday at 6:00 PM'), findsOneWidget);
    });
  });

  testWidgets('a date from another year shows its year', (tester) async {
    // 10 January 2027: the request was asked last year.
    await FakeClock(DateTime(2027, 1, 10, 12)).run(() async {
      final r = await _rig(tester);
      r.requests.put('mona', _request(r, 'a', at: DateTime(2026, 11, 4, 9)));
      await _open(tester);
      expect(find.text('Asked Nov 4, 2026: Weight'), findsOneWidget);
    });
  });
}

/// Photos whose watch fails with [failure] while one is set.
class _FlakyPhotos extends FakeSharedPhotos {
  _FlakyPhotos({required super.links, required super.coachUid});

  Object? failure;

  @override
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId) =>
      failure != null ? Stream.error(failure!) : super.watch(clientUid, linkId);
}
