// The whole coach and client flow on the real screens, with fakes only at the
// service boundary (coach-1 T13). One WidgetTester can't host two apps, so the
// two phones run one after the other: each step re-pumps the app for that
// account against the SAME fake server (links, profiles, photo store, API and
// access list), which carries the state between them, as Firestore would.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/state/shell_tabs.dart';
import 'package:workout_tracker/state/app_tab.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/checkin_screen.dart';
import 'package:workout_tracker/screens/coach/client_checkins_tab.dart' show SharedPhotoTile;
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/screens/coach/coach_checkin_screen.dart';
import 'package:workout_tracker/screens/coach/import_plan_screen.dart';
import 'package:workout_tracker/screens/coach/clients_screen.dart';
import 'package:workout_tracker/screens/coach/coach_program_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/widgets/coach_program_card.dart';
import 'package:workout_tracker/screens/coach/accept_coach_screen.dart';
import 'package:workout_tracker/screens/coach/invite_sheet.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/coach_workout_events.dart';
import 'package:workout_tracker/state/workout_hooks.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:workout_tracker/screens/coach/client_workout_screen.dart';
import 'package:workout_tracker/widgets/contact_buttons.dart';

import '../cloud/client_data_test.dart' show pushed;
import '../support/fake_push_server.dart';
import '../support/harness.dart';

/// A 1x1 PNG, so the avatar decodes like a real photo would.
const _png = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xFF, 0xFF, 0x3F,
  0x00, 0x05, 0xFE, 0x02, 0xFE, 0xA7, 0x35, 0x81, 0x84, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
  0x44, 0xAE, 0x42, 0x60, 0x82,
];

class _Library extends ImagePicker {
  _Library(this.dir);
  final Directory dir;

  @override
  bool supportsImageSource(ImageSource source) => source == ImageSource.gallery;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async =>
      XFile((File('${dir.path}/pick.jpg')..writeAsBytesSync(_png)).path);
}

/// The client's camera and library: a new small image for every shot.
class _Camera extends ImagePicker {
  _Camera(this.dir);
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
      XFile((File('${dir.path}/shot_${_n++}.png')..writeAsBytesSync(_png)).path);
}

/// What both phones share: the server.
class _Server {
  _Server(Directory docs) : avatars = FakeAvatarStorage(docs), picker = _Library(docs) {
    api = FakeCoachApi(
      links: links,
      profiles: profiles,
      uid: () => caller,
      programs: programs,
      templates: templates,
      remote: remote,
      checkins: requests,
      avatarOf: (uid, v) {
        final bytes = avatars.objects[AvatarStorage.pathOf(uid, v)];
        return bytes == null ? null : Uint8List.fromList(bytes);
      },
    );
    // Any account can coach while the fleet switch is on (20 Nov).
    source.fleet = true;
  }

  final links = FakeCoachLinks();
  final profiles = FakePublicProfiles();
  final FakeAvatarStorage avatars;
  final ImagePicker picker;
  final source = FakeCoachAccessSource();

  /// The one Firestore both phones sync with and the coach reads (plan 2).
  final remote = FakeSyncRemote();
  final programs = FakeCoachPrograms();
  final templates = FakeCoachTemplates();
  late final FakeCoachApi api;

  /// Coach-4: the check-in requests the server writes, the account's photo
  /// images in Storage (both phones', so the coach's fake can read a
  /// client's), and what the coach reads of the photos a client shares.
  final requests = FakeCheckinRequests();
  final photoFiles = FakePhotoStorage();
  late final shared = FakeSharedPhotos(links: links, coachUid: () => caller);

  /// Coach-3: the token documents and workout events both phones write, and
  /// the server that turns changes into pushes for them.
  final tokens = FakePushTokens();
  final events = FakeCoachEvents();
  final phones = <String, FakePushMessaging>{};
  late final push = FakePushServer(
    links: links,
    programs: programs,
    events: events,
    profiles: profiles,
    tokens: tokens,
    phones: phones,
    requests: requests,
    remote: remote,
  );

  /// Firestore's query of the coach's photos read: [shared] follows the
  /// client's photo records (`sharedWithLink`, pose, check-in) and their
  /// images in [photoFiles], as each change is committed.
  void mirrorPhotos(String clientUid) {
    final known = <String, ({String link, SharedPhoto photo})>{};
    void sync() {
      final records = remote.docs(clientUid, 'photos');
      final now = <String, ({String link, SharedPhoto photo})>{};
      for (final MapEntry(key: id, value: data) in records.entries) {
        final link = data['sharedWithLink'];
        if (link is! String) continue;
        final parsed = FirestoreSharedPhotos.parse([(id, data)]);
        if (parsed.isNotEmpty) now[id] = (link: link, photo: parsed.single);
      }
      for (final id in known.keys.where((id) => !now.containsKey(id)).toList()) {
        shared.unshare(id);
      }
      for (final MapEntry(key: id, value: v) in now.entries) {
        if (known[id] == v) continue;
        final image = photoFiles.objects[PhotoStorage.pathOf(clientUid, id)]?.bytes ?? Uint8List(0);
        shared.share(clientUid, v.photo, linkId: v.link, bytes: image);
      }
      known
        ..clear()
        ..addAll(now);
    }

    final watch = remote.newestChange(clientUid, 'photos').listen((_) => sync());
    addTearDown(watch.cancel);
  }

  /// Who the fake API sees calling: the phone being driven.
  String? caller;
}

/// One phone, signed in as [email] (whose account already has its [name], as a
/// real account does, so signing in doesn't put this phone's own name on the profile), consenting to backup (with body
/// data when [bodyData]: a phone of an account that has it, so its sync doesn't withdraw it), on the allow-list.
/// [slot] fixes its uid ([FakeAuthService] numbers accounts from 1 in each app,
/// so a phone adds placeholders before its own).
Future<AppHarness> _phone(
  WidgetTester tester,
  _Server s, {
  required String email,
  required String name,
  required int slot,
  FakePushMessaging? push,
  ImagePicker? picker,
  bool bodyData = false,
}) async {
  // The other phone's app goes away first, or its navigator and snack bar
  // would be reused by the new one.
  await tester.pumpWidget(const SizedBox());
  late CoachGate gate;
  final app = await pumpApp(
    tester,
    // A phone of its own: nothing of the other phone's is on it (M1).
    ownDatabase: true,
    seed: (db) async => expect(await db.query('checkins'), isEmpty, reason: 'a new phone starts empty'),
    profiles: s.profiles,
    avatars: s.avatars,
    coachApi: s.api,
    coachLinks: s.links,
    coachPrograms: s.programs,
    coachTemplates: s.templates,
    syncRemote: s.remote,
    imagePicker: picker ?? s.picker,
    checkinRequests: s.requests,
    sharedPhotos: s.shared,
    photoFiles: s.photoFiles,
    push: push,
    pushTokens: s.tokens,
    coachEvents: s.events,
    coachGate: (a) => gate = CoachGate(account: a, source: s.source),
  );
  addTearDown(gate.dispose);
  for (var i = 1; i < slot; i++) {
    app.auth.addAccount(email: 'filler$i@example.com', password: 'secret123');
  }
  app.auth.addAccount(email: email, password: 'secret123', displayName: name);
  app.auth.signInAs(email);
  await tester.pumpAndSettle();
  await app.account.recordConsent(bodyData: bodyData);
  s.source.allowed.add(app.account.user!.uid);
  await gate.refresh();
  await tester.pumpAndSettle();
  s.caller = app.account.user!.uid;
  if (push != null) s.phones[s.caller!] = push;
  return app;
}

Future<void> _go(WidgetTester tester, String route, {Object? arguments}) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(route, arguments: arguments);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('coach invites, client accepts, both see the link, coach removes it', (tester) async {
    final docs = Directory.systemTemp.createTempSync('two_accounts');
    addTearDown(() => docs.deleteSync(recursive: true));
    final s = _Server(docs);

    // Phone 1, the coach: a profile with a photo, then an invite.
    var app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
    final coachUid = app.account.user!.uid;
    await s.profiles.save(PublicProfile(uid: coachUid, name: 'Karim', isCoach: true));
    await tester.pumpAndSettle();
    await _go(tester, AppRoutes.profile);
    await tester.tap(find.text('Change photo'));
    await tester.pumpAndSettle();
    expect(s.profiles[coachUid]?.photoVersion, isNotNull, reason: 'the photo is on the profile');
    expect(s.avatars.uploads, 1);
    await tester.enterText(_field('Name'), 'Karim');
    await tester.enterText(_field('WhatsApp'), '+201012345678');
    await tester.enterText(_field('Gym'), 'Iron Works');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(s.profiles[coachUid]!.name, 'Karim');
    expect(s.profiles[coachUid]!.photoVersion, isNotNull, reason: 'saving keeps the photo');

    await _go(tester, AppRoutes.clients);
    expect(find.text('Invite your first client'), findsOneWidget);
    await tester.tap(find.byTooltip('Invite a client'));
    await tester.pumpAndSettle();
    final code = tester.widget<Text>(find.byKey(InviteSheet.codeKey)).data!;
    expect(code, matches(RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}$')));

    // Phone 2, the client: types the code, sees the coach, accepts with body off.
    app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
    final clientUid = app.account.user!.uid;
    expect(clientUid, isNot(coachUid));
    await _go(tester, AppRoutes.profile);
    await tester.enterText(_field('Name'), 'Mona');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(s.profiles[clientUid]!.name, 'Mona');
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await _go(tester, AppRoutes.myCoach);
    expect(find.text('Enter code'), findsOneWidget);
    await tester.tap(find.text('Enter code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), code.replaceAll('-', '').toLowerCase());
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, code, reason: 'formatted XXXX-XXXX');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(find.text('Karim'), findsWidgets);
    expect(find.text('Iron Works'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget, reason: "the preview shows the coach's photo");
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    final linkId = '${coachUid}_$clientUid';
    expect(s.links[linkId]!.active, isTrue);
    expect(s.links[linkId]!.shareBody, isFalse);
    expect(find.byType(MyCoachScreen), findsOneWidget);
    expect(find.text('Karim'), findsWidgets);
    expect(find.text('WhatsApp'), findsOneWidget);

    // Phone 1 again: the coach's list shows the client.
    app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
    expect(app.account.user!.uid, coachUid);
    await _go(tester, AppRoutes.clients);
    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Invite your first client'), findsNothing);

    // Phone 2 again: Settings › Coach shows the coach with WhatsApp; body on.
    app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
    await _go(tester, AppRoutes.myCoach);
    expect(find.text('Karim'), findsWidgets);
    expect(find.byType(ContactButtons), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(app.account.consent!.includesBodyData, isTrue, reason: 'consent turns on with the switch');
    expect(s.links[linkId]!.shareBody, isTrue);

    // Phone 1: the coach removes the client.
    app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
    await _go(tester, AppRoutes.clients);
    await tester.tap(find.byTooltip('More for Mona'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(s.links[linkId]!.active, isFalse);
    expect(find.text('Invite your first client'), findsOneWidget);

    // Phone 2: the unlinked state, no error.
    await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
    await _go(tester, AppRoutes.myCoach);
    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('Enter code'), findsOneWidget);
    expect(find.text('End coaching'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('coach sends a program, client starts it and trains, coach sees it live', (tester) async {
    // Wednesday 4 November 2026, 7 pm.
    await FakeClock(DateTime(2026, 11, 4, 19)).run(() async {
      final docs = Directory.systemTemp.createTempSync('two_accounts');
      addTearDown(() => docs.deleteSync(recursive: true));
      final s = _Server(docs);

      // Phone 1, the coach, makes an invite; phone 2, Mona, takes it with body on.
      var app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
      final coachUid = app.account.user!.uid;
      await s.profiles.save(PublicProfile(uid: coachUid, name: 'Karim'));
      final code = (await s.api.createInvite()).code;

      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
      final clientUid = app.account.user!.uid;
      final linkId = '${coachUid}_$clientUid';
      await s.profiles.save(PublicProfile(uid: clientUid, name: 'Mona'));
      // The server reads Back up & sync from the head's consent, which a phone
      // writes with its first upload; this one hasn't uploaded yet.
      s.remote.seedHead(clientUid, {
        ...?s.remote.headData(clientUid),
        'consent': {'cloudAt': 1, 'version': 1},
      });
      await s.api.accept(code, body: true);
      expect(s.links[linkId]!.shareBody, isTrue);
      await app.sync.syncNow();
      await tester.pumpAndSettle();

      // Phone 1: three routines, then Clients › Mona › Plan › Send a program.
      app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
      // In order: each is filed in My workouts after the last (owner, 4 Dec).
      for (final (id, name, exercise) in [
        ('push', 'Push', 'seed-bench-press'),
        ('pull', 'Pull', 'seed-lat-pulldown'),
        ('legs', 'Legs', 'seed-back-squat'),
      ]) {
        await app.routines.save(Routine(id: id, name: name, createdAt: DateTime(2026)), [
          RoutineExercise(
            id: '$id-1',
            routineId: id,
            exerciseId: exercise,
            targetSets: 3,
            targetReps: 5,
            targetWeight: 60,
            orderInRoutine: 0,
          ),
        ]);
      }
      await _go(tester, AppRoutes.clients);
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send a program'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New program'));
      await tester.pumpAndSettle();
      final editor = find.byType(ProgramEditorScreen);
      expect(editor, findsOneWidget);
      Future<void> reveal(Finder f) => tester.scrollUntilVisible(f, 200,
          scrollable: find.descendant(of: editor, matching: find.byType(Scrollable)).first);
      final addRoutines = find.text('Add existing days');
      if (addRoutines.evaluate().isEmpty) await reveal(addRoutines);
      await tester.ensureVisible(addRoutines);
      await tester.tap(addRoutines);
      await tester.pumpAndSettle();
      for (final n in ['Push', 'Pull', 'Legs']) {
        final tile = find.widgetWithText(CheckboxListTile, n);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
      }
      await tester.pumpAndSettle();
      final add = find.text('Add 3 days');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final send = find.text('Send to Mona');
      if (send.hitTestable().evaluate().isEmpty) await reveal(send);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      final sent = s.api.sent.single;
      expect(sent.clientUid, clientUid);
      expect(sent.program.days.map((d) => d.name), ['Push', 'Pull', 'Legs']);
      expect(find.byType(ProgramEditorScreen), findsNothing);
      expect(find.textContaining('Sent '), findsWidgets);

      // Phone 2: the card, the preview, Start this program.
      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
      // A phone that has synced once before, as Mona's has: this one is new,
      // so its first sync asks what to do with the account's data; take it.
      await app.sync.syncNow();
      if (app.sync.status == BackupStatus.needsChoice) {
        await app.sync.resolveOwnerMismatch(eraseThisPhone: true);
      }
      // Mona already trains her own program, running; her phone's clock is a
      // year ahead of the server's, so it began "after" the coach's accept.
      await app.routines.save(Routine(id: 'own', name: 'Own Day', createdAt: DateTime(2026)), [
        const RoutineExercise(
          id: 'own-1',
          routineId: 'own',
          exerciseId: 'seed-bench-press',
          targetSets: 3,
          targetReps: 5,
          targetWeight: 60,
          orderInRoutine: 0,
        ),
      ]);
      await app.routines.createProgram('Own Program', ['own'], now: DateTime(2027, 11, 4));
      await app.sync.syncNow();
      await tester.pumpAndSettle();
      final name = sent.program.name;
      expect(find.text('Karim sent you $name'), findsOneWidget);
      await tester.ensureVisible(find.byKey(CoachProgramCard.openKey));
      await tester.tap(find.byKey(CoachProgramCard.openKey));
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);
      await tester.tap(find.byKey(CoachProgramScreen.startKey));
      // The accept, then the sync the screen waits for.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('$name is your plan. Up next: Push.'), findsOneWidget);
      expect(find.byType(CoachProgramScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      final program = app.routines.activeProgram!;
      final days = app.routines.routinesIn(program.id);
      expect([for (final d in days) d.name], ['Push', 'Pull', 'Legs']);
      expect({for (final d in days) d.folder}, {'From Coach Karim'});
      // The Programs page lists it, running.
      Provider.of<ShellTabs>(tester.element(find.byType(HomeScreen)), listen: false).show(AppTab.routines);
      await tester.pumpAndSettle();
      expect(find.text(program.name), findsWidgets, reason: 'the accepted program is on the client\'s Programs page');

      // Day 1: a set, finished, synced.
      final at = DateTime(2026, 11, 4, 18);
      await app.sessions.insertSession(WorkoutSession(
        id: 'day-1',
        date: at,
        durationSeconds: 0,
        routineId: days.first.id,
        name: days.first.name,
      ));
      await app.sessions.insertSet(const SetEntry(
        id: 'day-1-1',
        sessionId: 'day-1',
        exerciseId: 'seed-bench-press',
        actualReps: 5,
        actualWeight: 60,
        setNumber: 1,
      ));
      await app.sessions.finishSession('day-1', 3600, at.add(const Duration(hours: 1)));
      await app.history.load();
      await app.sync.syncNow();
      await tester.pumpAndSettle();

      // Phone 1: the week line, then Mona's page.
      app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
      await _go(tester, AppRoutes.clients);
      expect(find.text('1/3 workouts this week · Last workout Today'), findsOneWidget);
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.text('1 set · 300 kg'), findsOneWidget, reason: "Mona's workout is listed with its set");
      expect(find.text('1 set · 150 kg'), findsNothing);

      // Her phone pushes a second finished workout while the page is open.
      final later = DateTime(2026, 11, 4, 18, 30);
      s.remote
        ..seed(
          clientUid,
          'sessions',
          'extra',
          pushed(
            SyncEntity.session,
            WorkoutSession(
              id: 'extra',
              date: later,
              durationSeconds: 1800,
              finishedAt: later.add(const Duration(minutes: 30)),
              name: 'Arms',
            ).toMap(),
          ),
        )
        ..seed(
          clientUid,
          'sets',
          'extra-1',
          pushed(
            SyncEntity.set,
            const SetEntry(
              id: 'extra-1',
              sessionId: 'extra',
              exerciseId: 'seed-curl',
              actualReps: 10,
              actualWeight: 15,
              setNumber: 1,
            ).toMap(),
            extra: {'exerciseName': 'Curl'},
          ),
        );
      await tester.pumpAndSettle();
      expect(find.text('1 set · 150 kg'), findsOneWidget, reason: 'appears without reopening');
      expect(find.text('1 set · 300 kg'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Plan'));

      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      expect(find.text('Started on Nov 4.'), findsOneWidget);

      // Mona ends coaching: the open page goes back to Clients.
      await s.links.endAsClient(linkId);
      await tester.pumpAndSettle();
      expect(find.byType(ClientScreen), findsNothing);
      expect(find.byType(ClientsScreen), findsOneWidget);
      expect(find.text('You no longer coach this client.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('pushes reach the other phone and open the right screen', (tester) async {
    // Wednesday 4 November 2026, 7 pm; the clock moves only when the test says.
    final time = FakeClock(DateTime(2026, 11, 4, 19));
    await time.run(() async {
      final docs = Directory.systemTemp.createTempSync('two_accounts');
      addTearDown(() => docs.deleteSync(recursive: true));
      final s = _Server(docs);
      // Both phones are installed with notifications allowed; each has its own FCM token.
      FakePushMessaging fcm(String token) => FakePushMessaging()
        ..nextToken = token
        ..state = PushPermission.granted
        ..canAsk = false;
      final coachFcm = fcm('coach-token'), clientFcm = fcm('client-token');
      final banner = find.byType(SnackBarAction);

      // Phone 1, the coach, makes an invite; phone 2, Mona, takes it.
      var app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1, push: coachFcm);
      final coachUid = app.account.user!.uid;
      await s.profiles.save(PublicProfile(uid: coachUid, name: 'Karim'));
      final code = (await s.api.createInvite()).code;
      expect(s.tokens.byUid[coachUid]!.values.single.token, 'coach-token', reason: "the coach's phone registered");

      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2, push: clientFcm);
      final clientUid = app.account.user!.uid;
      final linkId = '${coachUid}_$clientUid';
      await s.profiles.save(PublicProfile(uid: clientUid, name: 'Mona'));
      s.remote.seedHead(clientUid, {
        ...?s.remote.headData(clientUid),
        'consent': {'cloudAt': 1, 'version': 1},
      });
      expect(s.tokens.byUid[clientUid]!.values.single.token, 'client-token', reason: "Mona's phone registered");
      await s.api.accept(code, body: false);
      expect(s.links[linkId]!.active, isTrue);

      // The coach's phone is open: the accept is a banner; Open shows Mona's page.
      app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1, push: coachFcm);
      await s.push.deliver();
      await tester.pumpAndSettle();
      expect(find.text('Mona accepted your invite'), findsOneWidget);
      expect(find.text('See their training in Clients.'), findsOneWidget);
      expect(s.push.sent.single.push.targetId, '', reason: 'a link needs no target');
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.text('Mona'), findsWidgets);

      // She turns on PR pushes on the Plan tab.
      await tester.ensureVisible(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      final prSwitch = find.widgetWithText(SwitchListTile, 'When Mona sets a personal record');
      await tester.ensureVisible(prSwitch);
      await tester.tap(prSwitch);
      await tester.pumpAndSettle();
      expect(s.links[linkId]!.notifyPRs, isTrue);
      expect(s.links[linkId]!.notifyWorkouts, isFalse);

      // The coach sends a program (the sheet is covered by the first two tests).
      final day = SharedRoutine(
        name: 'Push',
        exercises: [
          SharedExercise(
            exerciseId: 'seed-bench-press',
            name: 'Bench Press',
            muscleGroup: 'Chest',
            equipment: 'Barbell',
            sets: 3,
            reps: 5,
            weightKg: 100,
            restSeconds: 120,
          ),
        ],
        includesWeights: true,
        program: SharedProgramDay(name: 'Push Pull Legs', day: 0, daysPerWeek: 1),
      );
      final sentId = await s.api.sendProgram(
        clientUid,
        CoachProgramPayload(name: 'Push Pull Legs', daysPerWeek: 1, days: [day]),
      );

      // Phone 2, with the app in the background: the push is tapped; preview, Start.
      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2, push: clientFcm);
      await app.sync.syncNow();
      if (app.sync.status == BackupStatus.needsChoice) {
        await app.sync.resolveOwnerMismatch(eraseThisPhone: true);
      }
      await tester.pumpAndSettle();
      s.push.background.add(clientUid);
      await s.push.deliver();
      await tester.pumpAndSettle();
      expect(s.push.sent, hasLength(2), reason: 'the coach is not told of their own send');
      final toClient = s.push.sent.last;
      expect(toClient.uid, clientUid);
      expect(toClient.push.type, 'programSent');
      expect(toClient.push.targetId, sentId);
      expect(toClient.push.title, 'Coach Karim sent you Push Pull Legs');
      expect(find.byType(CoachProgramScreen), findsOneWidget);
      await tester.tap(find.byKey(CoachProgramScreen.startKey));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Push Pull Legs is your plan.'), findsOneWidget);
      s.push.background.remove(clientUid);

      // She trains 105 kg x 5 over a 100 kg history, finishes and syncs.
      Future<void> bench(String session, String id, double kg) => app.sessions.insertSet(SetEntry(
            id: id,
            sessionId: session,
            exerciseId: 'seed-bench-press',
            actualReps: 5,
            actualWeight: kg,
            setNumber: 1,
          ));
      final earlier = clock.now().subtract(const Duration(days: 3));
      await app.sessions.insertSession(WorkoutSession(id: 'old', date: earlier, durationSeconds: 0, name: 'Push'));
      await bench('old', 'old-1', 100);
      await app.sessions.finishSession('old', 3600, earlier.add(const Duration(hours: 1)));
      await app.history.load();

      final routineId = app.routines.routinesIn(app.routines.activeProgram!.id).first.id;
      await app.sessions.insertSession(WorkoutSession(
        id: 'today',
        date: clock.now(),
        durationSeconds: 0,
        routineId: routineId,
        name: 'Push',
      ));
      await bench('today', 'today-1', 105);
      time.advance(const Duration(minutes: 45));
      final hooks = Provider.of<WorkoutHooks>(tester.element(find.byType(Navigator).first), listen: false);
      await app.sessions.finishSession('today', 2700, clock.now());
      await hooks.finished('today');
      await app.history.load();
      time.advance(const Duration(minutes: 1));
      await app.sync.syncNow();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      final events = Provider.of<CoachWorkoutEvents?>(tester.element(find.byType(Navigator).first), listen: false)!;
      await events.idle;
      await tester.pumpAndSettle();
      expect(s.events.written.map((e) => (e.uid, e.sessionId, e.prs)), [(clientUid, 'today', 1)]);

      // The coach's phone, in the background: one newRecord push; the tap opens the workout over Mona's page.
      app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1, push: coachFcm);
      s.push.background.add(coachUid);
      await s.push.deliver();
      await tester.pumpAndSettle();
      final record = s.push.sent.where((p) => p.push.type == 'newRecord').single;
      expect(record.uid, coachUid);
      expect(record.push.title, 'Mona set a personal record');
      expect(record.push.targetId, 'today');
      expect(find.byType(ClientWorkoutScreen), findsOneWidget);
      expect(find.byType(ClientScreen, skipOffstage: false), findsOneWidget, reason: "Mona's page is under the workout");
      expect(find.textContaining('105 kg × 5'), findsOneWidget);
      await s.push.deliver();
      expect(s.push.sent.where((p) => p.push.type == 'newRecord'), hasLength(1), reason: 'one push per workout');
      s.push.background.remove(coachUid);

      // The coach goes back to Home; Mona ends coaching; a banner, and Open lands on Clients.
      // (On her page the page's own "no longer coach" line would take the banner's place.)
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav
        ..pop()
        ..pop();
      await tester.pumpAndSettle();
      await s.links.endAsClient(linkId);
      await s.push.deliver();
      await tester.pumpAndSettle();
      expect(find.text('Mona ended coaching'), findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.byType(ClientsScreen), findsOneWidget);
      expect(find.byType(ClientScreen), findsNothing);
      expect(find.text('Invite your first client'), findsOneWidget);
      expect(find.text('Mona'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('check-in asked, answered and reviewed; photos shared and unshared', (tester) async {
    // Wednesday 4 November 2026, 7 pm; the clock moves only when the test says.
    final time = FakeClock(DateTime(2026, 11, 4, 19));
    await time.run(() async {
      final docs = Directory.systemTemp.createTempSync('two_accounts');
      addTearDown(() => docs.deleteSync(recursive: true));
      final s = _Server(docs);
      final camera = _Camera(docs);
      FakePushMessaging fcm(String token) => FakePushMessaging()
        ..nextToken = token
        ..state = PushPermission.granted
        ..canAsk = false;
      final coachFcm = fcm('coach-token'), clientFcm = fcm('client-token');
      final banner = find.byType(SnackBarAction);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      // The server's writes and the sync they wait for.
      Future<void> settle() async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }

      Future<AppHarness> coach() => _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1, push: coachFcm);
      // Mona's phone, synced with her account (each launch here is a new
      // install). Her first check-in turns body data on for her account,
      // so her later phones agree with it on.
      Future<AppHarness> mona({bool bodyData = true}) async {
        final app = await _phone(tester, s,
            email: 'mona@example.com', name: 'Mona', slot: 2, push: clientFcm, picker: camera, bodyData: bodyData);
        await app.sync.syncNow();
        if (app.sync.status == BackupStatus.needsChoice) {
          await app.sync.resolveOwnerMismatch(eraseThisPhone: true);
        }
        await tester.pumpAndSettle();
        return app;
      }

      // A photo in her Progress photos, then shared from the gallery's Select.
      Future<String> shareFromGallery(AppHarness app, DateTime takenAt) async {
        final file = File('${app.documents.path}/gallery_${takenAt.day}.png')..writeAsBytesSync(_png);
        final id = (await app.progressPhotos.add([file.path], takenAt: takenAt)).single.id;
        // An earlier snack is gone first: it would cover the selection bar.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        await _go(tester, AppRoutes.progressPhotos);
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel(RegExp('^Progress photo, ')).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Share with coach'));
        await settle();
        expect(find.text('Shared 1 photo with Coach Karim.'), findsOneWidget);
        expect(find.byTooltip('Shared with Coach Karim'), findsOneWidget);
        return id;
      }

      // Phone 1, the coach, makes an invite; phone 2, Mona, takes it with body off.
      var app = await coach();
      final coachUid = app.account.user!.uid;
      await s.profiles.save(PublicProfile(uid: coachUid, name: 'Karim'));
      final code = (await s.api.createInvite()).code;
      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2, push: clientFcm, picker: camera);
      final clientUid = app.account.user!.uid;
      final linkId = '${coachUid}_$clientUid';
      await s.profiles.save(PublicProfile(uid: clientUid, name: 'Mona'));
      s.remote.seedHead(clientUid, {
        ...?s.remote.headData(clientUid),
        'consent': {'cloudAt': 1, 'version': 1},
      });
      await s.api.accept(code, body: false);
      expect(s.links[linkId]!.shareBody, isFalse);
      s.mirrorPhotos(clientUid);

      // The coach asks for photos and weight from Mona's Check-ins.
      app = await coach();
      await s.push.deliver();
      await _go(tester, AppRoutes.clients);
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Check-ins'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Check-ins'));
      await tester.pumpAndSettle();
      await tap(find.text('Ask for a check-in'));
      await tap(find.text('Ask now'));
      expect(s.api.checkinCalls.single.parts, {CheckinPart.photos, CheckinPart.weight});
      expect(find.text('Waiting'), findsOneWidget);
      final first = s.requests.of(clientUid).single;

      // Mona's phone, in the background: the push is tapped; the Check-in
      // screen with only those parts.
      app = await mona(bodyData: false);
      s.push.background.add(clientUid);
      await s.push.deliver();
      await tester.pumpAndSettle();
      s.push.background.remove(clientUid);
      final asked = s.push.sent.last;
      expect((asked.uid, asked.push.type, asked.push.targetId), (clientUid, 'checkinRequested', first.id));
      expect(asked.push.title, 'Coach Karim wants your check-in: photos and weight');
      expect(find.byType(CheckinScreen), findsOneWidget);
      expect(find.text('Check-in for Coach Karim'), findsOneWidget);
      expect(find.byKey(CheckinScreen.scanKey), findsNothing);
      expect(find.byKey(CheckinScreen.noteKey), findsNothing);
      expect(find.byKey(CheckinScreen.weightKey), findsOneWidget);
      // Ruling R4(b): she is told the weight reaches the coach with body sharing off.
      expect(
        find.text("The weight and InBody you send here go to your coach, though they don't see your other body data."),
        findsOneWidget,
      );

      // Front and Side taken, 80.4 kg, Send.
      for (final pose in [PhotoPose.front, PhotoPose.side]) {
        await tap(find.byKey(CheckinScreen.takeKey(pose)));
        await tap(find.byKey(CheckinScreen.shootKey));
      }
      await tester.enterText(find.byKey(CheckinScreen.weightKey), '80.4');
      await tester.pump();
      await tap(find.byKey(CheckinScreen.sendKey));
      await settle();
      expect(find.byType(CheckinScreen), findsNothing);
      expect(find.text('Sent. Coach Karim will see it shortly.'), findsOneWidget);
      final firstCheckin = app.checkins.all.single;
      expect(app.account.consent!.includesBodyData, isTrue, reason: 'sending a weight turned body data on');
      expect(firstCheckin.weightKg, 80.4);
      expect(firstCheckin.photoIds, hasLength(2));
      await app.sync.syncNow();
      await settle();
      expect(s.remote.docs(clientUid, 'checkins').keys, [firstCheckin.id], reason: 'synced');
      expect(s.photoFiles.imagesOf(clientUid).keys, unorderedEquals(firstCheckin.photoIds));

      // The coach's phone, open: a banner; Open shows the review with both photos and the weight.
      app = await coach();
      await s.push.deliver();
      await tester.pumpAndSettle();
      final submitted = s.push.sent.last;
      expect((submitted.uid, submitted.push.type, submitted.push.targetId), (coachUid, 'checkinSubmitted', firstCheckin.id));
      expect(s.requests[first.id]!.status, 'answered');
      expect(find.text('Mona sent their check-in'), findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.byType(CoachCheckinScreen), findsOneWidget);
      expect(find.byType(SharedPhotoTile), findsNWidgets(2));
      expect(find.text('Front · Nov 4'), findsOneWidget);
      expect(find.text('Side · Nov 4'), findsOneWidget);
      expect(find.text("This is Mona's first check-in."), findsOneWidget);
      final review = find.descendant(of: find.byType(CoachCheckinScreen), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('80.4 kg'), 200, scrollable: review);
      expect(find.text('80.4 kg'), findsOneWidget);

      // Two days on, the coach asks for her weight again; she sends 79.9 kg.
      time.advance(const Duration(days: 2));
      await s.api.requestCheckin(clientUid, parts: {CheckinPart.weight}, now: true);
      app = await mona();
      s.push.background.add(clientUid);
      await s.push.deliver();
      await tester.pumpAndSettle();
      s.push.background.remove(clientUid);
      expect(s.push.sent.last.push.title, 'Coach Karim wants your check-in: weight');
      expect(find.byKey(CheckinScreen.takeKey(PhotoPose.front)), findsNothing);
      await tester.enterText(find.byKey(CheckinScreen.weightKey), '79.9');
      await tester.pump();
      await tap(find.byKey(CheckinScreen.sendKey));
      await settle();
      expect(find.text('Sent. Coach Karim will see it shortly.'), findsOneWidget);
      final secondCheckin = app.checkins.all.firstWhere((c) => c.id != firstCheckin.id);
      await app.sync.syncNow();
      await settle();

      // And she shares one more photo from her gallery.
      final sharing = app.photoSharing;
      final extra = await shareFromGallery(app, DateTime(2026, 11, 6, 8));
      expect(s.events.photoEvents.single.photoIds, [extra]);

      // The coach's phone: both are told; the last banner is the photo's.
      app = await coach();
      await s.push.deliver();
      await tester.pumpAndSettle();
      expect([for (final p in s.push.sent.skip(s.push.sent.length - 2)) (p.uid, p.push.type, p.push.title)], [
        (coachUid, 'checkinSubmitted', 'Mona sent their check-in'),
        (coachUid, 'photosShared', 'Mona shared a photo'),
      ]);
      expect(find.text('Mona shared a photo'), findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.text('Shared photos'), findsOneWidget);
      expect(find.byType(SharedPhotoTile), findsNWidgets(3), reason: 'the check-in photos and the gallery one');
      expect(find.text('Nov 6'), findsOneWidget);

      // The second check-in beside the first.
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushNamed(AppRoutes.coachCheckin, arguments: {'linkId': linkId, 'checkinId': secondCheckin.id});
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('79.9 kg, −0.5 kg since Nov 4'), 200,
          scrollable: find.descendant(of: find.byType(CoachCheckinScreen), matching: find.byType(Scrollable)).first);
      expect(find.text('79.9 kg, −0.5 kg since Nov 4'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();

      // She stops sharing the gallery photo: it leaves the open grid, no reload.
      await sharing.unshare(clientUid, [extra]);
      await tester.pumpAndSettle();
      expect(find.byType(SharedPhotoTile), findsNWidgets(2));
      expect(find.text('Nov 6'), findsNothing);

      // Mona, with a shared photo on this phone, ends coaching: her phone's
      // marks go, and the coach's reads are refused.
      app = await mona();
      final last = await shareFromGallery(app, DateTime(2026, 11, 6, 18));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await _go(tester, AppRoutes.myCoach);
      await tester.tap(find.text('End coaching'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
      await settle();
      expect(s.links[linkId]!.active, isFalse);
      expect(find.text('Scan code'), findsOneWidget);
      expect(app.progressPhotos.shared, isEmpty, reason: 'no photo is marked shared on her phone');
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      await _go(tester, AppRoutes.progressPhotos);
      expect(find.byTooltip('Shared with Coach Karim'), findsNothing);

      s.caller = coachUid;
      // The watch is refused, and done, as Firestore's listener is (M7).
      await expectLater(
        s.shared.watch(clientUid, linkId),
        emitsInOrder([
          emitsError(isA<SyncRemoteException>().having((e) => e.kind, 'kind', SyncErrorKind.permissionDenied)),
          emitsDone,
        ]),
      );
      await expectLater(
        s.shared.image(clientUid, last),
        throwsA(isA<SyncRemoteException>().having((e) => e.kind, 'kind', SyncErrorKind.permissionDenied)),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the coach imports a PDF and sends it', (tester) async {
    await FakeClock(DateTime(2026, 11, 6, 19)).run(() async {
      final docs = Directory.systemTemp.createTempSync('two_accounts');
      addTearDown(() => docs.deleteSync(recursive: true));
      final s = _Server(docs);
      // The fake server reads any PDF as the functions' fixture: three days.
      final fixture = jsonDecode(File('functions/test/fixtures/import_answer.json').readAsStringSync()) as Map<String, Object?>;
      final read = ImportedPlan.fromJson({...fixture, 'used': 0, 'allowance': 100});
      s.api.importAnswer = CoachProgramPayload(name: read.name, daysPerWeek: read.daysPerWeek, days: read.days);
      expect(read.days, hasLength(3));

      var app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
      final coachUid = app.account.user!.uid;
      await s.profiles.save(PublicProfile(uid: coachUid, name: 'Karim'));
      final code = (await s.api.createInvite()).code;
      app = await _phone(tester, s, email: 'mona@example.com', name: 'Mona', slot: 2);
      final clientUid = app.account.user!.uid;
      await s.profiles.save(PublicProfile(uid: clientUid, name: 'Mona'));
      s.remote.seedHead(clientUid, {
        ...?s.remote.headData(clientUid),
        'consent': {'cloudAt': 1, 'version': 1},
      });
      await s.api.accept(code, body: false);

      // The coach: Clients › Mona › Plan › Send a program › Import a PDF.
      app = await _phone(tester, s, email: 'karim@example.com', name: 'Karim', slot: 1);
      await _go(tester, AppRoutes.clients);
      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send a program'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import a PDF'));
      await tester.pumpAndSettle();
      expect(find.byType(ImportPlanScreen), findsOneWidget);
      final pdf = Uint8List(64)..setRange(0, 5, utf8.encode('%PDF-'));
      app.picker.next = PickedDocument(name: 'plan.pdf', bytes: pdf);
      await tester.tap(find.text('Choose a PDF'));
      await tester.pumpAndSettle();
      expect(s.api.imports, 1);
      expect(find.text(read.name), findsOneWidget);
      for (final day in read.days) {
        expect(find.text(day.name), findsOneWidget);
      }
      expect(find.text('1 of 100 imports used this month.'), findsOneWidget);

      final open = find.text('Open in the editor');
      if (open.evaluate().isEmpty) {
        await tester.scrollUntilVisible(open, 200, scrollable: find.byType(Scrollable).last);
      }
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      final editor = find.byType(ProgramEditorScreen);
      expect(editor, findsOneWidget);
      expect(s.api.sent, isEmpty, reason: 'nothing goes before the coach sends');
      final send = find.text('Send to Mona');
      if (send.hitTestable().evaluate().isEmpty) {
        await tester.scrollUntilVisible(send, 200,
            scrollable: find.descendant(of: editor, matching: find.byType(Scrollable)).first);
      }
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();

      final sent = s.api.sent.single;
      expect(sent.clientUid, clientUid);
      expect(sent.program.name, read.name);
      expect([for (final d in sent.program.days) d.name], [for (final d in read.days) d.name]);
      expect([for (final d in sent.program.days) d.exercises.length], [3, 3, 3]);
      expect(find.byType(ProgramEditorScreen), findsNothing);
      expect(s.programs.of(clientUid).single.program.name, read.name, reason: "waiting on Mona's phone");
      expect(tester.takeException(), isNull);
    });
  });
}
