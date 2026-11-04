// The whole coach and client flow on the real screens, with fakes only at the
// service boundary (coach-1 T13). One WidgetTester can't host two apps, so the
// two phones run one after the other: each step re-pumps the app for that
// account against the SAME fake server (links, profiles, photo store, API and
// access list), which carries the state between them, as Firestore would.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/coach/accept_coach_screen.dart';
import 'package:workout_tracker/screens/coach/invite_sheet.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/widgets/contact_buttons.dart';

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

/// What both phones share: the server.
class _Server {
  _Server(Directory docs) : avatars = FakeAvatarStorage(docs), picker = _Library(docs) {
    api = FakeCoachApi(
      links: links,
      profiles: profiles,
      uid: () => caller,
      avatarOf: (uid, v) {
        final bytes = avatars.objects[AvatarStorage.pathOf(uid, v)];
        return bytes == null ? null : Uint8List.fromList(bytes);
      },
    );
    // Both demo accounts are on coach_access (Ruling 7): the gate is fleet && allowed.
    source.fleet = true;
  }

  final links = FakeCoachLinks();
  final profiles = FakePublicProfiles();
  final FakeAvatarStorage avatars;
  final ImagePicker picker;
  final source = FakeCoachAccessSource();
  late final FakeCoachApi api;

  /// Who the fake API sees calling: the phone being driven.
  String? caller;
}

/// One phone, signed in as [email] (whose account already has its [name], as a
/// real account does, so signing in doesn't put this phone's own name on the profile), consenting to backup, on the allow-list.
/// [slot] fixes its uid ([FakeAuthService] numbers accounts from 1 in each app,
/// so a phone adds placeholders before its own).
Future<AppHarness> _phone(WidgetTester tester, _Server s, {required String email, required String name, required int slot}) async {
  // The other phone's app goes away first, or its navigator and snack bar
  // would be reused by the new one.
  await tester.pumpWidget(const SizedBox());
  late CoachGate gate;
  final app = await pumpApp(
    tester,
    profiles: s.profiles,
    avatars: s.avatars,
    coachApi: s.api,
    coachLinks: s.links,
    imagePicker: s.picker,
    coachGate: (a) => gate = CoachGate(account: a, source: s.source),
  );
  addTearDown(gate.dispose);
  for (var i = 1; i < slot; i++) {
    app.auth.addAccount(email: 'filler$i@example.com', password: 'secret123');
  }
  app.auth.addAccount(email: email, password: 'secret123', displayName: name);
  app.auth.signInAs(email);
  await tester.pumpAndSettle();
  await app.account.recordConsent(bodyData: false);
  s.source.allowed.add(app.account.user!.uid);
  await gate.refresh();
  await tester.pumpAndSettle();
  s.caller = app.account.user!.uid;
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
    await _go(tester, AppRoutes.profile);
    await tester.enterText(_field('Name'), 'Karim');
    await tester.enterText(_field('WhatsApp'), '+201012345678');
    await tester.enterText(_field('Gym'), 'Iron Works');
    await tester.tap(find.text('Change photo'));
    await tester.pumpAndSettle();
    expect(s.profiles[coachUid]?.photoVersion, isNotNull, reason: 'the photo is on the profile');
    expect(s.avatars.uploads, 1);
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
}
