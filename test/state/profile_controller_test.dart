import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/profile_controller.dart';

import '../support/harness.dart';

Future<(AppHarness, ProfileController, FakePublicProfiles, FakeAvatarStorage)> _signedIn(
  WidgetTester tester,
) async {
  final profiles = FakePublicProfiles();
  final docs = Directory.systemTemp.createTempSync('profile_controller');
  addTearDown(() => docs.deleteSync(recursive: true));
  final avatars = FakeAvatarStorage(docs);
  final app = await pumpApp(tester, profiles: profiles, avatars: avatars);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  final controller = ProfileController(
    account: app.account,
    profiles: profiles,
    avatars: avatars,
    settings: app.settings,
  );
  addTearDown(controller.dispose);
  await tester.pumpAndSettle();
  return (app, controller, profiles, avatars);
}

void main() {
  testWidgets('save normalizes the phone and mirrors the name', (tester) async {
    final (app, controller, profiles, _) = await _signedIn(tester);
    final uid = app.account.user!.uid;

    final ok = await _drive(tester, controller.save(
      name: '  Mona  ',
      whatsapp: '010 1234 5678',
      phone: '0020 100 000 0000',
      instagram: '@mona.lifts',
      bio: ' ',
      gym: 'Iron',
    ));
    await tester.pumpAndSettle();

    expect(ok, isTrue);
    final saved = profiles[uid]!;
    expect(saved.name, 'Mona');
    expect(saved.whatsapp, '+201012345678');
    expect(saved.phone, '+201000000000');
    expect(saved.instagram, 'mona.lifts');
    expect(saved.bio, isNull, reason: 'blank clears');
    expect(saved.gym, 'Iron');
    expect(controller.profile, saved);
    expect(app.account.user!.displayName, 'Mona', reason: 'the account name follows');
    expect(app.settings.displayName, 'Mona', reason: 'and the phone');
    expect(controller.error, isNull);
  });

  testWidgets('save refuses a blank name and a number that is not one', (tester) async {
    final (app, controller, profiles, _) = await _signedIn(tester);

    expect(await _drive(tester, controller.save(name: '   ')), isFalse);
    expect(controller.error, 'Enter your name.');
    expect(await _drive(tester, controller.save(name: 'Mona', whatsapp: '12345')), isFalse);
    expect(controller.error, startsWith('Enter the number with its country code'));
    expect(await _drive(tester, controller.save(name: 'Mona', instagram: 'no spaces')), isFalse);
    expect(profiles[app.account.user!.uid]?.name, isNot('Mona'), reason: 'nothing written');
  });

  testWidgets('setPhoto uploads then writes photoVersion', (tester) async {
    final (app, controller, profiles, avatars) = await _signedIn(tester);
    final uid = app.account.user!.uid;
    await _drive(tester, controller.save(name: 'Mona', gym: 'Iron'));
    final jpeg = File('${Directory.systemTemp.createTempSync('pick').path}/p.jpg')..writeAsBytesSync([1, 2, 3]);
    addTearDown(() => jpeg.parent.deleteSync(recursive: true));

    final at = DateTime.utc(2026, 11, 4, 12);
    final ok = await _drive(tester, withClock(Clock.fixed(at), () => controller.setPhoto(XFile(jpeg.path))));

    final version = at.millisecondsSinceEpoch;
    expect(ok, isTrue);
    expect(avatars.objects.keys, [AvatarStorage.pathOf(uid, version)]);
    expect(profiles[uid]!.photoVersion, version);
    expect(profiles[uid]!.gym, 'Iron', reason: 'the rest of the profile stays');
  });

  testWidgets('removePhoto clears photoVersion and deletes the files', (tester) async {
    final (app, controller, profiles, avatars) = await _signedIn(tester);
    final uid = app.account.user!.uid;
    avatars.seed(uid, 5, [1]);
    await profiles.save((await _fresh(tester, controller, profiles, uid)).copyWith(photoVersion: 5));
    await tester.pumpAndSettle();

    expect(await _drive(tester, controller.removePhoto()), isTrue);

    expect(profiles[uid]!.photoVersion, isNull);
    expect(avatars.objects, isEmpty);
  });

  testWidgets('offline save sets error and keeps the fields', (tester) async {
    final (app, controller, profiles, _) = await _signedIn(tester);
    profiles.offline = true;

    final ok = await _drive(tester, controller.save(name: 'Mona', whatsapp: '+201012345678'));

    expect(ok, isFalse);
    expect(controller.error, startsWith("Couldn't save your profile"));
    expect(controller.busy, isFalse);
    expect(profiles[app.account.user!.uid]?.whatsapp, isNull);
    expect(controller.profile?.whatsapp, isNull);

    profiles.offline = false;
    expect(await _drive(tester, controller.save(name: 'Mona')), isTrue);
    expect(controller.error, isNull, reason: 'a success clears it');
  });

  testWidgets('a write that never answers fails after 15 s, not a spinner', (tester) async {
    final silent = _Silent();
    final docs = Directory.systemTemp.createTempSync('profile_silent');
    addTearDown(() => docs.deleteSync(recursive: true));
    final app = await pumpApp(tester, profiles: silent, avatars: FakeAvatarStorage(docs));
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    final controller = ProfileController(
        account: app.account, profiles: silent, avatars: FakeAvatarStorage(docs), settings: app.settings);
    addTearDown(controller.dispose);

    bool? result;
    unawaited(controller.save(name: 'Mona').then((v) => result = v));
    await tester.pump(const Duration(seconds: 5));
    expect(controller.busy, isTrue);
    await tester.pump(const Duration(seconds: 11));
    expect(result, isFalse);
    expect(controller.busy, isFalse);
    expect(controller.error, startsWith("Couldn't save your profile"));
  });

  testWidgets('a photo uploaded but not saved reports it and keeps the old version', (tester) async {
    final (app, controller, profiles, avatars) = await _signedIn(tester);
    final uid = app.account.user!.uid;
    await _drive(tester, controller.save(name: 'Mona'));
    final jpeg = File('${Directory.systemTemp.createTempSync('pick2').path}/p.jpg')..writeAsBytesSync([1, 2, 3]);
    addTearDown(() => jpeg.parent.deleteSync(recursive: true));
    // The upload goes through; the profile write after it does not.
    final failing = _FailsAfterUpload(avatars, profiles);
    final c = ProfileController(account: app.account, profiles: failing, avatars: avatars, settings: app.settings);
    addTearDown(c.dispose);
    await tester.pumpAndSettle();

    expect(await _drive(tester, c.setPhoto(XFile(jpeg.path))), isFalse);

    expect(c.error, startsWith("Couldn't save the photo"));
    expect(profiles[uid]!.photoVersion, isNull, reason: 'the profile did not move');
    expect(avatars.objects, isNotEmpty, reason: 'the upload happened');
  });

  testWidgets('signing out drops the profile', (tester) async {
    final (app, controller, _, _) = await _signedIn(tester);
    await _drive(tester, controller.save(name: 'Mona'));
    await tester.pumpAndSettle();
    expect(controller.profile, isNotNull);

    await _drive(tester, app.account.signOut());
    await tester.pumpAndSettle();

    expect(controller.profile, isNull);
  });
}

/// Runs [call] to its end: the fake sign-in service answers a tick later,
/// which a test's fake clock only gives when pumped.
Future<T> _drive<T>(WidgetTester tester, Future<T> call) async {
  T? result;
  var done = false;
  unawaited(call.then((v) {
    result = v;
    done = true;
  }));
  while (!done) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return result as T;
}

Future<dynamic> _fresh(WidgetTester tester, ProfileController c, FakePublicProfiles profiles, String uid) async {
  await _drive(tester, c.save(name: 'Mona'));
  return profiles[uid]!;
}

/// A profile store whose writes never get an answer, as Firestore offline.
class _Silent extends FakePublicProfiles {
  @override
  Future<void> save(PublicProfile p) => Completer<void>().future;
}

/// Writes fail once a photo has been uploaded, the way the network can drop between the two.
class _FailsAfterUpload extends FakePublicProfiles {
  _FailsAfterUpload(this.avatars, this.inner);
  final FakeAvatarStorage avatars;
  final FakePublicProfiles inner;

  @override
  Stream<PublicProfile?> watch(String uid) => inner.watch(uid);

  @override
  Future<void> save(PublicProfile p) async {
    if (avatars.uploads > 0) throw StateError('offline');
    return inner.save(p);
  }
}
