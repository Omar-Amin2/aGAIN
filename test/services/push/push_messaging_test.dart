// What a coach push carries to the app (coach-3 T4): exactly
// {type, linkId, targetId}, and nothing the app can't route is kept.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';

void main() {
  group('PushPayload.fromData', () {
    test('keeps type, linkId and targetId', () {
      final p = PushPayload.fromData(
        {'type': 'programSent', 'linkId': 'c_u', 'targetId': 'p1'},
        title: 'Karim',
        body: 'New program',
      )!;
      expect(p.type, 'programSent');
      expect(p.linkId, 'c_u');
      expect(p.targetId, 'p1');
      expect(p.title, 'Karim');
      expect(p.body, 'New program');
    });

    test('without linkId → null', () {
      expect(PushPayload.fromData({'type': 'programSent', 'targetId': 'p1'}), isNull);
      expect(PushPayload.fromData({'type': 'programSent', 'linkId': '', 'targetId': 'p1'}), isNull);
    });

    test('without type → null', () {
      expect(PushPayload.fromData({'linkId': 'c_u'}), isNull);
      expect(PushPayload.fromData({'type': 3, 'linkId': 'c_u'}), isNull);
    });

    test("targetId missing → ''", () {
      expect(PushPayload.fromData({'type': 'linkEnded', 'linkId': 'c_u'})!.targetId, '');
    });
  });

  group('FakePushTokens refuses what the rules refuse', () {
    const ok = PushTokenEntry(token: 't', lang: 'en', platform: 'android');

    test('a valid entry is kept', () async {
      final tokens = FakePushTokens();
      await tokens.put('u1', 'install1', ok);
      expect(tokens.byUid['u1']!['install1']!.token, 't');
      await tokens.delete('u1', 'install1');
      expect(tokens.byUid['u1'], isEmpty);
    });

    test('bad shapes throw', () async {
      final tokens = FakePushTokens();
      expect(() => tokens.put('u1', 'x' * 65, ok), throwsA(anything));
      expect(() => tokens.put('u1', 'i', const PushTokenEntry(token: '', lang: 'en', platform: 'ios')),
          throwsA(anything));
      expect(() => tokens.put('u1', 'i', const PushTokenEntry(token: 't', lang: 'fr', platform: 'ios')),
          throwsA(anything));
      expect(() => tokens.put('u1', 'i', const PushTokenEntry(token: 't', lang: 'ar', platform: 'web')),
          throwsA(anything));
      expect(tokens.byUid, isEmpty);
    });
  });

  // Read from the files: no Dart test runs the native setup.
  group('native setup', () {
    test('Android: auto-init off, the coach channel and icon by default', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
      expect(manifest, contains('android:name="firebase_messaging_auto_init_enabled" android:value="false"'));
      expect(manifest,
          contains('android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="coach"'));
      expect(manifest, contains(
          'android:name="com.google.firebase.messaging.default_notification_icon" android:resource="@drawable/ic_stat_rest"'));
    });

    test('iOS: auto-init off, no silent-push background mode, APNs entitlement', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync().replaceAll(RegExp(r'\s+'), '');
      expect(plist, contains('<key>FirebaseMessagingAutoInitEnabled</key><false/>'));
      // Every push is a visible alert (functions/src/coach/push.ts), none is silent.
      expect(plist, isNot(contains('<string>remote-notification</string>')));
      expect(plist, contains('<string>audio</string>'));
      final entitlements = File('ios/Runner/Runner.entitlements').readAsStringSync().replaceAll(RegExp(r'\s+'), '');
      expect(entitlements, contains('<key>aps-environment</key><string>development</string>'));
    });
  });
}
