// Sharing progress photos from the gallery (coach-4 T6): Select, Share with
// coach and Stop sharing, the mark on a shared photo, the Shared filter, and
// all of it only while Coach is on and a coach is linked.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../support/harness.dart';
import 'coach/coach_rig.dart';

/// A photo a day from [firstDay], each its own file.
Future<List<ProgressPhoto>> _addPhotos(AppHarness app, int count, {DateTime? firstDay}) async {
  final start = firstDay ?? DateTime(2026, 10, 1, 8);
  final added = <ProgressPhoto>[];
  for (var i = 0; i < count; i++) {
    final source = File(p.join(app.documents.path, 'picked_$i.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF, i]);
    added.addAll(await app.progressPhotos.add([source.path], takenAt: start.add(Duration(days: i))));
  }
  return added;
}

Future<void> _openGallery(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.progressPhotos);
  await tester.pumpAndSettle();
  expect(find.byType(ProgressPhotosScreen), findsOneWidget);
}

Finder _tile(DateTime day) => find.bySemanticsLabel(RegExp('^Progress photo, ${RegExp.escape(_date(day))}'));

String _date(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

/// A signed-in lifter with Coach on, linked to Karim, and [count] photos.
Future<(CoachRig, List<ProgressPhoto>)> _linked(
  WidgetTester tester, {
  int count = 3,
  Size size = phoneSize,
  Map<String, Object> prefs = const {},
}) async {
  final r = await CoachRig.open(tester, size: size, prefs: prefs);
  await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
  r.links.put(r.link());
  await tester.pumpAndSettle();
  return (r, await _addPhotos(r.app, count));
}

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  testWidgets('select two, Share with coach → marks and the snack', (tester) async {
    final semantics = tester.ensureSemantics();
    final (r, photos) = await _linked(tester);
    await _openGallery(tester);

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.text('Share with coach'), findsOneWidget);
    expect(find.text('Your coach sees only the photos you share.'), findsOneWidget);
    await tester.tap(_tile(photos[0].takenAt));
    await tester.tap(_tile(photos[1].takenAt));
    await tester.pumpAndSettle();
    expect(find.text('2 photos selected'), findsOneWidget);

    await tester.tap(find.text('Share with coach'));
    await tester.pumpAndSettle();

    expect(find.text('Shared 2 photos with Coach Karim.'), findsOneWidget);
    expect(find.byTooltip('Shared with Coach Karim'), findsNWidgets(2));
    expect(r.app.progressPhotos.shared.map((x) => x.id), unorderedEquals([photos[0].id, photos[1].id]));
    expect(r.app.photoFiles.imagesOf(r.me).keys, unorderedEquals([photos[0].id, photos[1].id]));
    expect(r.app.events.photoEvents, hasLength(1));
    expect(r.app.events.photoEvents.single.photoIds, unorderedEquals([photos[0].id, photos[1].id]));
    expect(find.text('Select'), findsOneWidget, reason: 'back to the grid');
    semantics.dispose();
  });

  testWidgets('Stop sharing in Select takes the marks off, with its snack', (tester) async {
    final (r, photos) = await _linked(tester);
    await r.app.photoSharing.share(r.me, r.linkId, [photos[0].id, photos[1].id]);
    await tester.pumpAndSettle();
    await _openGallery(tester);

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(_tile(photos[0].takenAt));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();

    expect(find.text('Stopped sharing 1 photo.'), findsOneWidget);
    expect(r.app.progressPhotos.shared.map((x) => x.id), [photos[1].id]);
    expect(r.app.photoFiles.imagesOf(r.me).keys, [photos[1].id], reason: 'backup is off: its image went');
  });

  testWidgets("the photo's own page has Stop sharing", (tester) async {
    final semantics = tester.ensureSemantics();
    final (r, photos) = await _linked(tester);
    await r.app.photoSharing.share(r.me, r.linkId, [photos[0].id]);
    await tester.pumpAndSettle();
    await _openGallery(tester);

    expect(find.byTooltip('Shared with Coach Karim'), findsOneWidget, reason: 'the mark on the tile');
    await tester.tap(_tile(photos[0].takenAt));
    await tester.pumpAndSettle();
    expect(find.text('Shared with Coach Karim'), findsOneWidget);

    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();

    expect(r.app.progressPhotos.shared, isEmpty);
    expect(find.text('Stopped sharing 1 photo.'), findsOneWidget);
    expect(find.text('Stop sharing'), findsNothing);
    semantics.dispose();
  });

  testWidgets('offline: the share says so and marks nothing', (tester) async {
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) {}; // the failure is logged; not needed here
    try {
      final (r, photos) = await _linked(tester);
      await _openGallery(tester);
      r.app.photoFiles.offline = true;

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(_tile(photos[0].takenAt));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share with coach'));
      await tester.pumpAndSettle();

      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(r.app.progressPhotos.shared, isEmpty);
      expect(find.text('Share with coach'), findsOneWidget, reason: 'still choosing');
    } finally {
      debugPrint = print;
    }
  });

  testWidgets('a phone that does not back up: Share with coach says so and shares nothing', (tester) async {
    final (r, photos) = await _linked(tester);
    await r.anotherPhoneBacksUp(tester);
    await _openGallery(tester);

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(_tile(photos[0].takenAt));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share with coach'));
    await tester.pumpAndSettle();

    expect(
      find.text("This phone doesn't back up, so your coach can't get it from here. "
          'Send it from the phone your account backs up, or turn on live sync on all your phones.'),
      findsOneWidget,
    );
    expect(r.app.progressPhotos.shared, isEmpty);
    expect(r.app.photoFiles.imagesOf(r.me), isEmpty);
    expect(r.app.events.photoEvents, isEmpty);
  });

  testWidgets('the Shared filter shows only shared', (tester) async {
    final (r, photos) = await _linked(tester);
    await r.app.photoSharing.share(r.me, r.linkId, [photos[1].id]);
    await tester.pumpAndSettle();
    await _openGallery(tester);
    expect(_tile(photos[0].takenAt), findsOneWidget);

    await tester.tap(find.text('Shared'));
    await tester.pumpAndSettle();

    expect(_tile(photos[1].takenAt), findsOneWidget);
    expect(_tile(photos[0].takenAt), findsNothing);
    expect(_tile(photos[2].takenAt), findsNothing);

    await tester.tap(find.text('Shared'));
    await tester.pumpAndSettle();
    expect(_tile(photos[0].takenAt), findsOneWidget);
  });

  testWidgets('no coach: no Share with coach', (tester) async {
    final r = await CoachRig.open(tester);
    await _addPhotos(r.app, 2);
    await _openGallery(tester);

    expect(find.text('Select'), findsNothing);
    expect(find.text('Share with coach'), findsNothing);
    expect(find.text('Shared'), findsNothing);
  });

  testWidgets('gate off: no mark, no Select share', (tester) async {
    final app = await pumpApp(tester);
    final photos = await _addPhotos(app, 2);
    await app.progressPhotos.setShared([photos[0].id], 'coach-1_someone');
    await _openGallery(tester);

    expect(find.byTooltip(RegExp('^Shared with')), findsNothing);
    expect(find.text('Select'), findsNothing);
    expect(find.text('Share with coach'), findsNothing);
    expect(find.text('Shared'), findsNothing);
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: the selection bar\'s buttons are reachable', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (r, photos) = await _linked(
      tester,
      size: const Size(320, 568),
      prefs: {SettingsController.languageKey: 'arabic'},
    );
    await r.app.photoSharing.share(r.me, r.linkId, [photos[0].id]);
    await tester.pumpAndSettle();
    await _openGallery(tester);

    await tester.tap(find.text('تحديد'));
    await tester.pumpAndSettle();
    // The newest, not shared, and the oldest, shared: both buttons show.
    final tiles = find.bySemanticsLabel(RegExp('^صورة تقدم'));
    expect(tiles, findsNWidgets(3));
    await tester.tap(tiles.at(0));
    await tester.tap(tiles.at(2));
    await tester.pumpAndSettle();

    for (final label in ['شارك مع المدرّب', 'إيقاف المشاركة']) {
      final button = find.text(label);
      expect(button, findsOneWidget, reason: label);
      final rect = tester.getRect(button);
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(rect.left, greaterThanOrEqualTo(0), reason: label);
      expect(rect.right, lessThanOrEqualTo(screen.width), reason: label);
      expect(rect.bottom, lessThanOrEqualTo(screen.height), reason: '$label is on screen');
      expect(rect.top, greaterThanOrEqualTo(0), reason: label);
    }
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    semantics.dispose();
  });
}
