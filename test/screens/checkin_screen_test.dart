// The client's Check-in screen (coach-4 T9): only the parts the coach asked
// for, photos taken with a pose outline or picked from the app's own gallery,
// a draft that outlives the app, and Send once every part has a value.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/checkin_screen.dart';
import 'package:workout_tracker/screens/inbody_scan_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/state/checkin_draft_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/pose_outline.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import 'coach/coach_rig.dart';

/// A camera that hands back a small JPEG each time.
class _Camera extends ImagePicker {
  _Camera() : dir = Directory.systemTemp.createTempSync('wt_checkin_camera');

  final Directory dir;
  var _n = 0;

  @override
  bool supportsImageSource(ImageSource source) => true;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async =>
      XFile((File(p.join(dir.path, 'shot_${_n++}.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF, _n])).path);
}

PendingCheckin _request(String me, Set<CheckinPart> parts, {String id = 'req-1'}) => PendingCheckin(
  id: id,
  linkId: 'coach-1_$me',
  coachName: 'Karim',
  parts: parts,
  createdAt: DateTime(2026, 11, 5),
  dueAt: DateTime(2026, 11, 5),
);

/// Mona, coached by Karim, asked for [parts]; the Check-in screen open.
Future<CoachRig> _open(
  WidgetTester tester,
  Set<CheckinPart> parts, {
  Size size = phoneSize,
  Map<String, Object> prefs = const {},
  bool open = true,
}) async {
  final camera = _Camera();
  addTearDown(() => camera.dir.deleteSync(recursive: true));
  final r = await CoachRig.open(tester, size: size, prefs: prefs, imagePicker: camera);
  await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
  r.links.put(r.link());
  r.requests.put(r.me, _request(r.me, parts));
  await tester.pumpAndSettle();
  if (open) {
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.checkin, arguments: {'requestId': 'req-1'});
    await tester.pumpAndSettle();
  }
  return r;
}

/// A photo already in Mona's Progress photos, taken on [day].
Future<String> _galleryPhoto(CoachRig r, DateTime day) async {
  final f = File(p.join(r.app.documents.path, 'old_${day.millisecondsSinceEpoch}.jpg'))
    ..writeAsBytesSync([0xFF, 0xD8, 0xFF, day.day]);
  return (await r.app.progressPhotos.add([f.path], takenAt: day)).single.id;
}

CheckinDraft? _draft(CoachRig r) => CheckinDraftStore(r.app.prefs).of(r.me);

bool _sendOn(WidgetTester tester) =>
    tester.widget<PrimaryButton>(find.byKey(CheckinScreen.sendKey)).onPressed != null;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('only the asked parts show', (tester) async {
    await _open(tester, {CheckinPart.photos, CheckinPart.weight});

    expect(find.text('Check-in for Coach Karim'), findsOneWidget);
    expect(find.byKey(CheckinScreen.scanKey), findsNothing, reason: 'no InBody');
    expect(find.text('InBody'), findsNothing);
    expect(find.byKey(CheckinScreen.noteKey), findsNothing, reason: 'no note');
    for (final pose in PhotoPose.values) {
      expect(find.byKey(CheckinScreen.takeKey(pose)), findsOneWidget);
      expect(find.byKey(CheckinScreen.pickKey(pose)), findsOneWidget);
    }
    expect(find.byKey(CheckinScreen.weightKey), findsOneWidget);
    expect(find.text('Your coach sees what you send here, and these photos in your gallery as shared.'), findsOneWidget);
    // Ruling R4(b): the weight goes to the coach whatever the body switch says.
    expect(
      find.text("The weight and InBody you send here go to your coach, though they don't see your other body data."),
      findsOneWidget,
    );
    expect(find.text('Sending your weight or InBody stores it in your cloud backup so your coach can see it.'),
        findsOneWidget);
    expect(find.text('Send to Coach Karim'), findsOneWidget);
  });

  testWidgets('Send stays off with weight empty, and on with Front alone plus a weight', (tester) async {
    final r = await _open(tester, {CheckinPart.photos, CheckinPart.weight});
    await _galleryPhoto(r, DateTime(2026, 11, 1));
    expect(_sendOn(tester), isFalse);

    await _tap(tester, find.byKey(CheckinScreen.pickKey(PhotoPose.front)));
    await _tap(tester, find.bySemanticsLabel(RegExp('^Progress photo, ')).first);
    expect(_sendOn(tester), isFalse, reason: 'weight empty');
    expect(find.text('No side photo'), findsOneWidget);
    expect(find.text('No back photo'), findsOneWidget);
    expect(find.text('No front photo'), findsNothing);

    await tester.enterText(find.byKey(CheckinScreen.weightKey), '0');
    await tester.pump();
    expect(_sendOn(tester), isFalse, reason: 'not a weight');

    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.pump();
    expect(_sendOn(tester), isTrue);
  });

  testWidgets("taking Front shows the outline then stores a photo with pose front and the draft's checkinId",
      (tester) async {
    final r = await _open(tester, {CheckinPart.photos});
    await _tap(tester, find.byKey(CheckinScreen.takeKey(PhotoPose.front)));

    expect(find.byType(PoseOutline), findsOneWidget);
    expect(find.text('Face the camera'), findsOneWidget);
    expect(
      find.text('Arms a little away from your body, your whole body in the photo, the same light as last time.'),
      findsOneWidget,
    );
    expect(r.app.progressPhotos.photos, isEmpty, reason: 'not before the camera');

    await _tap(tester, find.byKey(CheckinScreen.shootKey));

    final photo = r.app.progressPhotos.photos.single;
    expect(photo.pose, PhotoPose.front);
    expect(photo.checkinId, _draft(r)!.checkinId);
    expect(_draft(r)!.photoIds, {PhotoPose.front: photo.id});
    expect(find.text('No front photo'), findsNothing);
    expect(_sendOn(tester), isTrue, reason: 'one pose fills the photos part');
  });

  testWidgets('each pose can take its photo from the phone library, as the camera does', (tester) async {
    final r = await _open(tester, {CheckinPart.photos});
    for (final pose in PhotoPose.values) {
      expect(find.byKey(CheckinScreen.libraryKey(pose)), findsOneWidget);
    }
    await _tap(tester, find.byKey(CheckinScreen.libraryKey(PhotoPose.side)));

    final photo = r.app.progressPhotos.photos.single;
    expect(photo.pose, PhotoPose.side);
    expect(photo.checkinId, _draft(r)!.checkinId);
    expect(_draft(r)!.photoIds, {PhotoPose.side: photo.id});
    expect(find.text('No side photo'), findsNothing);
    expect(find.text('No front photo'), findsOneWidget);
  });

  testWidgets("taking a pose again clears the replaced photo's tags", (tester) async {
    final r = await _open(tester, {CheckinPart.photos});
    await _tap(tester, find.byKey(CheckinScreen.takeKey(PhotoPose.front)));
    await _tap(tester, find.byKey(CheckinScreen.shootKey));
    final first = _draft(r)!.photoIds[PhotoPose.front]!;
    await _tap(tester, find.byKey(CheckinScreen.takeKey(PhotoPose.front)));
    await _tap(tester, find.byKey(CheckinScreen.shootKey));

    final second = _draft(r)!.photoIds[PhotoPose.front]!;
    expect(second, isNot(first));
    expect(r.app.progressPhotos.find(first)!.checkinId, isNull, reason: 'still in the gallery, out of the check-in');
    expect(r.app.progressPhotos.find(first)!.pose, isNull);
    expect(r.app.progressPhotos.find(second)!.pose, PhotoPose.front);
  });

  testWidgets('one photo picked for a second pose leaves the first', (tester) async {
    final r = await _open(tester, {CheckinPart.photos});
    final id = await _galleryPhoto(r, DateTime(2026, 11, 1));
    await _tap(tester, find.byKey(CheckinScreen.pickKey(PhotoPose.front)));
    await _tap(tester, find.bySemanticsLabel(RegExp('^Progress photo, ')).first);
    await _tap(tester, find.byKey(CheckinScreen.pickKey(PhotoPose.side)));
    await _tap(tester, find.bySemanticsLabel(RegExp('^Progress photo, ')).first);

    expect(_draft(r)!.photoIds, {PhotoPose.side: id});
    expect(r.app.progressPhotos.find(id)!.pose, PhotoPose.side);
  });

  testWidgets('a request answered on another phone: Send says so and keeps the draft', (tester) async {
    final r = await _open(tester, {CheckinPart.weight});
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.pump();
    // The server has it answered; this phone's list, between retries,
    // hasn't heard yet.
    r.requests.failWatchers(StateError('gone'), terminal: true);
    await tester.pump();
    r.requests.answer('req-1', 'ck-other');
    await tester.pump();
    expect(find.byKey(CheckinScreen.weightKey), findsOneWidget, reason: 'the list still has it');
    await _tap(tester, find.byKey(CheckinScreen.sendKey));

    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(find.text("This check-in isn't open any more."), findsWidgets);
    expect(r.app.checkins.all, isEmpty);
    expect(_draft(r)!.weightKg, 80);
  });

  testWidgets('From your photos lists the gallery\'s photos and tags the picked one side', (tester) async {
    final r = await _open(tester, {CheckinPart.photos});
    final older = await _galleryPhoto(r, DateTime(2026, 10, 1));
    final newer = await _galleryPhoto(r, DateTime(2026, 11, 1));
    await _tap(tester, find.byKey(CheckinScreen.pickKey(PhotoPose.side)));

    final tiles = find.bySemanticsLabel(RegExp('^Progress photo, '));
    expect(tiles, findsNWidgets(2));
    // Newest first.
    await _tap(tester, tiles.first);

    final picked = r.app.progressPhotos.find(newer)!;
    expect(picked.pose, PhotoPose.side);
    expect(picked.checkinId, _draft(r)!.checkinId);
    expect(r.app.progressPhotos.find(older)!.pose, isNull);
    expect(_draft(r)!.photoIds, {PhotoPose.side: newer});
  });

  testWidgets('a draft survives a rebuild of the app', (tester) async {
    final first = await _open(tester, {CheckinPart.weight, CheckinPart.note});
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.enterText(find.byKey(CheckinScreen.noteKey), 'Slept badly');
    await tester.pump();
    final key = CheckinDraftStore.keyFor(first.me);
    final kept = first.app.prefs.getString(key)!;
    final checkinId = (jsonDecode(kept) as Map)['checkinId'];

    // The app again, from the same preferences: the old tree goes first.
    await tester.pumpWidget(const SizedBox());
    final again = await _open(tester, {CheckinPart.weight, CheckinPart.note}, prefs: {key: kept});
    expect(again.me, first.me);
    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(CheckinScreen.weightKey)).controller!.text, '80');
    expect(tester.widget<TextField>(find.byKey(CheckinScreen.noteKey)).controller!.text, 'Slept badly');
    expect(_draft(again)!.checkinId, checkinId);
  });

  testWidgets('a draft of another request is replaced, with a new checkinId', (tester) async {
    final r = await _open(tester, {CheckinPart.weight}, open: false);
    final old = CheckinDraft.start('req-0').copyWith(weightKg: () => 70);
    await CheckinDraftStore(r.app.prefs).save(r.me, old);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.checkin, arguments: {'requestId': 'req-1'});
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byKey(CheckinScreen.weightKey)).controller!.text, isEmpty);
    expect(_draft(r)!.requestId, 'req-1');
    expect(_draft(r)!.checkinId, isNot(old.checkinId));
  });

  testWidgets('weight shows in the lifter\'s unit and is kept in kg', (tester) async {
    final r = await _open(tester, {CheckinPart.weight}, open: false);
    await r.app.settings.setUnit(WeightUnit.lb);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.checkin, arguments: {'requestId': 'req-1'});
    await tester.pumpAndSettle();
    expect(find.text('lb'), findsOneWidget);
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '176.4');
    await tester.pump();
    expect(_draft(r)!.weightKg, closeTo(80, 0.05));
  });

  testWidgets('InBody in a check-in opens the scan without Pro', (tester) async {
    final r = await _open(tester, {CheckinPart.inbody});
    expect(r.app.pro.isPro, isFalse);
    await _tap(tester, find.byKey(CheckinScreen.scanKey));

    expect(find.byType(ProScreen), findsNothing);
    expect(find.text('Scan an InBody sheet'), findsOneWidget);
  });

  testWidgets('a typed InBody scan fills the part, body fat included without Pro', (tester) async {
    final r = await _open(tester, {CheckinPart.inbody});
    await _tap(tester, find.byKey(CheckinScreen.typeKey));
    expect(find.text('Body fat · Pro'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Body fat'), '18');
    await _tap(tester, find.text('Save scan'));

    expect(find.byType(CheckinScreen), findsOneWidget);
    final scanId = _draft(r)!.scanId!;
    expect(r.app.body.scan(scanId)!.values.map((k, m) => MapEntry(k.dbName, m.value)), {'bodyFat': 18});
    expect(_sendOn(tester), isTrue);
  });

  testWidgets("a weight typed on the check-in is already in the InBody scan's weight row", (tester) async {
    final r = await _open(tester, {CheckinPart.inbody, CheckinPart.weight});
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '81.5');
    await tester.pump();
    await _tap(tester, find.byKey(CheckinScreen.typeKey));

    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Body weight')).controller!.text, '81.5');
    await _tap(tester, find.text('Save scan'));
    expect(r.app.body.scan(_draft(r)!.scanId!)!.values[MeasurementKind.weight]!.value, 81.5);
    expect(_draft(r)!.weightKg, 81.5);
  });

  testWidgets("the InBody scan's weight fills the check-in's weight box: entered once", (tester) async {
    final r = await _open(tester, {CheckinPart.inbody, CheckinPart.weight});
    await _tap(tester, find.byKey(CheckinScreen.typeKey));
    await tester.enterText(find.widgetWithText(TextField, 'Body weight'), '79.2');
    await _tap(tester, find.text('Save scan'));

    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(CheckinScreen.weightKey)).controller!.text, '79.2');
    expect(_draft(r)!.weightKg, 79.2);
    expect(_sendOn(tester), isTrue, reason: 'both parts are filled, the weight typed once');
  });

  testWidgets("a scan's weight is not copied into a check-in that did not ask for one", (tester) async {
    final r = await _open(tester, {CheckinPart.inbody});
    await _tap(tester, find.byKey(CheckinScreen.typeKey));
    await tester.enterText(find.widgetWithText(TextField, 'Body weight'), '79.2');
    await _tap(tester, find.text('Save scan'));

    expect(_draft(r)!.weightKg, isNull);
  });

  // Coach-4 final review I2: a phone that isn't the backed-up one, without
  // live sync, would keep the check-in in its outbox for good.
  testWidgets('Send on a phone that does not back up says so, keeps the draft and writes nothing', (tester) async {
    final r = await _open(tester, {CheckinPart.weight});
    await r.anotherPhoneBacksUp(tester);
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.pump();
    await _tap(tester, find.byKey(CheckinScreen.sendKey));

    expect(
      find.text("This phone doesn't back up, so your coach can't get it from here. "
          'Send it from the phone your account backs up, or turn on live sync on all your phones.'),
      findsOneWidget,
    );
    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(r.app.checkins.all, isEmpty);
    expect(_draft(r)!.weightKg, 80);
  });

  testWidgets('offline Send keeps the draft, with the offline line, and writes nothing', (tester) async {
    final r = await _open(tester, {CheckinPart.weight});
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.pump();
    r.app.network.online = false;
    await _tap(tester, find.byKey(CheckinScreen.sendKey));

    expect(find.text("You're offline. Connect and try again."), findsOneWidget);
    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(r.app.checkins.all, isEmpty);
    expect(_draft(r)!.weightKg, 80);
  });

  testWidgets('Send writes the check-in, says so and closes', (tester) async {
    final r = await _open(tester, {CheckinPart.photos, CheckinPart.weight});
    await _tap(tester, find.byKey(CheckinScreen.takeKey(PhotoPose.front)));
    await _tap(tester, find.byKey(CheckinScreen.shootKey));
    await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
    await tester.pump();
    final checkinId = _draft(r)!.checkinId;
    await _tap(tester, find.byKey(CheckinScreen.sendKey));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.byType(CheckinScreen), findsNothing);
    expect(find.text('Sent. Coach Karim will see it shortly.'), findsOneWidget);
    expect(r.app.checkins.all.single.id, checkinId);
    expect(_draft(r), isNull);
  });

  testWidgets("a request no longer open says so, with nothing to fill in", (tester) async {
    final r = await _open(tester, {CheckinPart.weight});
    r.requests.answer('req-1', 'ck-9');
    await tester.pumpAndSettle();

    expect(find.text("This check-in isn't open any more."), findsOneWidget);
    expect(find.byKey(CheckinScreen.weightKey), findsNothing);
    expect(find.byKey(CheckinScreen.sendKey), findsNothing);

    // Close takes the lifter back out of the dead end.
    await _tap(tester, find.byKey(CheckinScreen.closeKey));
    expect(find.byType(CheckinScreen), findsNothing);
  });

  group('Arabic', () {
    setUpAll(() async => L10n.init());
    tearDown(L10n.reset);

    testWidgets('Arabic at text scale 2.0 on 320×568: Send reachable', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final r = await _open(
        tester,
        CheckinPart.values.toSet(),
        size: const Size(320, 568),
        prefs: {SettingsController.languageKey: 'arabic'},
      );
      expect(tester.takeException(), isNull);
      expect(L10n.isArabic, isTrue);
      expect(find.text('أرسل إلى المدرّب Karim'), findsOneWidget);
      expect(englishOnScreen(tester, alsoKept: {'Karim', 'InBody'}), isEmpty);

      // Every part, InBody to the note, scrolls into view and takes a value.
      await _tap(tester, find.byKey(CheckinScreen.typeKey));
      expect(find.byType(InBodyScanScreen), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byType(InBodyScanScreen), matching: find.byType(TextField)).first, '80');
      final save = find.descendant(of: find.byType(InBodyScanScreen), matching: find.byType(PrimaryButton));
      await tester.scrollUntilVisible(save, 300,
          scrollable: find.descendant(of: find.byType(InBodyScanScreen), matching: find.byType(Scrollable)).first);
      await _tap(tester, save);
      expect(find.byType(InBodyScanScreen), findsNothing);
      expect(_draft(r)!.scanId, isNotNull);
      await _tap(tester, find.byKey(CheckinScreen.takeKey(PhotoPose.back)));
      expect(find.text('أدر ظهرك للكاميرا'), findsOneWidget);
      await _tap(tester, find.byKey(CheckinScreen.shootKey));
      await tester.ensureVisible(find.byKey(CheckinScreen.weightKey));
      await tester.enterText(find.byKey(CheckinScreen.weightKey), '80');
      await tester.ensureVisible(find.byKey(CheckinScreen.noteKey));
      await tester.enterText(find.byKey(CheckinScreen.noteKey), 'نمت جيدًا');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(r.app.progressPhotos.photos.single.pose, PhotoPose.back);

      // The scan's "saved" snack is over the bottom bar for its few seconds.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      final send = find.byKey(CheckinScreen.sendKey);
      final box = tester.getRect(send);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.bottom, lessThanOrEqualTo(568));
      expect(_sendOn(tester), isTrue, reason: 'every part has a value');
      final checkinId = _draft(r)!.checkinId;
      await tester.tap(send);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(find.byType(CheckinScreen), findsNothing);
      expect(find.text('أُرسلت. سيراها المدرّب Karim قريبًا.'), findsOneWidget);
      final sent = r.app.checkins.all.single;
      expect(sent.id, checkinId);
      expect(sent.inbody.values, [80]);
      expect(sent.weightKg, 80);
      expect(sent.note, 'نمت جيدًا');
      expect(tester.takeException(), isNull);
    });
  });
}
