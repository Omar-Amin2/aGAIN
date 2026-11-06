import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/firebase_options.dart';

/// Guards the generated Firebase config against drifting apart: a re-run of
/// `flutterfire configure` for the wrong app, or a regenerated plist without
/// the matching Google sign-in URL scheme, fails here instead of on a phone.
void main() {
  const projectId = 'workout-tracker-csen1114';
  const androidAppId = '1:564199385688:android:ec87b8a89c9446578af82d';
  const iosAppId = '1:564199385688:ios:28d7f58a2f571c8e8af82d';

  String read(String path) => File(path).readAsStringSync();

  /// The `<string>` value under [key] in a flat plist.
  String? plistString(String plist, String key) => RegExp(
        '<key>${RegExp.escape(key)}</key>\\s*<string>([^<]*)</string>',
      ).firstMatch(plist)?.group(1);

  final applicationId = RegExp(r'applicationId = "([^"]+)"')
      .firstMatch(read('android/app/build.gradle.kts'))!
      .group(1)!;
  // The iOS bundle id is named once, in AppIdentity.xcconfig; Runner's and
  // every other target's are made from it (P8 part 4, the Live Activity).
  final bundleId = RegExp(r'^APP_BUNDLE_ID = ([\w.]+)$', multiLine: true)
      .firstMatch(read('ios/AppIdentity.xcconfig'))!
      .group(1)!;

  test("Runner's bundle id is AppIdentity.xcconfig's", () {
    final runner = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);')
        .allMatches(read('ios/Runner.xcodeproj/project.pbxproj'))
        .map((m) => m.group(1)!)
        .toSet();
    expect(runner, containsAll(['"\$(APP_BUNDLE_ID)"', '"\$(APP_BUNDLE_ID).RunnerTests"']));
    expect(runner.where((id) => !id.contains(r'$(APP_BUNDLE_ID)')), isEmpty, reason: 'no id written out twice');
  });

  test('Dart options point at the project and both registered apps', () {
    expect(DefaultFirebaseOptions.android.projectId, projectId);
    expect(DefaultFirebaseOptions.android.appId, androidAppId);
    expect(DefaultFirebaseOptions.ios.projectId, projectId);
    expect(DefaultFirebaseOptions.ios.appId, iosAppId);
    expect(DefaultFirebaseOptions.ios.iosBundleId, bundleId);
  });

  test('google-services.json matches the Android app and has its OAuth client', () {
    final json = jsonDecode(read('android/app/google-services.json')) as Map<String, dynamic>;
    expect((json['project_info'] as Map)['project_id'], projectId);

    final client = (json['client'] as List).cast<Map<String, dynamic>>().single;
    final info = client['client_info'] as Map<String, dynamic>;
    expect(info['mobilesdk_app_id'], androidAppId);
    expect((info['android_client_info'] as Map)['package_name'], applicationId);

    final oauth = (client['oauth_client'] as List).cast<Map<String, dynamic>>();
    // Type 1 exists only once a signing SHA is registered; without it Google
    // sign-in on Android fails with DEVELOPER_ERROR.
    final android = oauth.where((c) => c['client_type'] == 1);
    expect(android, isNotEmpty, reason: 'register the debug SHA-1, then re-download');
    expect((android.first['android_info'] as Map)['package_name'], applicationId);
    // Type 3 is the web client that Credential Manager needs as serverClientId.
    expect(oauth.where((c) => c['client_type'] == 3), isNotEmpty);

    final gradle = read('android/app/build.gradle.kts');
    expect(gradle, contains('id("com.google.gms.google-services")'));
  });

  test('GoogleService-Info.plist and Info.plist agree for Google sign-in', () {
    final service = read('ios/Runner/GoogleService-Info.plist');
    expect(plistString(service, 'PROJECT_ID'), projectId);
    expect(plistString(service, 'GOOGLE_APP_ID'), iosAppId);
    expect(plistString(service, 'BUNDLE_ID'), bundleId);
    final clientId = plistString(service, 'CLIENT_ID');
    final reversed = plistString(service, 'REVERSED_CLIENT_ID');
    expect(clientId, DefaultFirebaseOptions.ios.iosClientId);

    final info = read('ios/Runner/Info.plist');
    expect(plistString(info, 'GIDClientID'), clientId);
    final schemes = RegExp(
      r'<key>CFBundleURLSchemes</key>\s*<array>(.*?)</array>',
      dotAll: true,
    ).firstMatch(info)?.group(1);
    expect(schemes, contains('<string>$reversed</string>'));
  });

  test('firebase.json deploys the rules and indexes in this repo', () {
    final json = jsonDecode(read('firebase.json')) as Map<String, dynamic>;
    final firestore = json['firestore'] as Map<String, dynamic>;
    expect(firestore['rules'], 'firestore.rules');
    expect(firestore['indexes'], 'firestore.indexes.json');
    expect(File('firestore.indexes.json').existsSync(), isTrue);

    final rc = jsonDecode(read('.firebaserc')) as Map<String, dynamic>;
    expect((rc['projects'] as Map)['default'], projectId);
  });

  test('both hosting sites rewrite /api/coach/import to coachImport before /api/coach/**', () {
    final json = jsonDecode(read('firebase.json')) as Map<String, dynamic>;
    final sites = (json['hosting'] as List).cast<Map<String, dynamic>>();
    expect(sites.map((s) => s['site']), ['againgym', projectId]);
    for (final site in sites) {
      final rewrites = (site['rewrites'] as List).cast<Map<String, dynamic>>();
      int at(String source) => rewrites.indexWhere((r) => r['source'] == source);
      final import = at('/api/coach/import');
      expect(import, isNot(-1), reason: site['site'] as String);
      expect(rewrites[import]['function'], {'functionId': 'coachImport', 'region': 'europe-west1'});
      // Hosting takes the first match, so the import's rule must come first.
      expect(import, lessThan(at('/api/coach/**')), reason: site['site'] as String);
    }
  });

  test('firestore.indexes.json declares the TTL policies (claims and coach events)', () {
    final json = jsonDecode(read('firestore.indexes.json')) as Map<String, dynamic>;
    final ttl = [
      for (final o in json['fieldOverrides'] as List)
        if ((o as Map)['ttl'] == true) '${o['collectionGroup']}.${o['fieldPath']}',
    ];
    expect(ttl, containsAll(['mcp_deleted.expireAt', 'coach_pushes.expireAt', 'coachEvents.at']));
  });

  test('the indexes declare checkins (linkId, submittedAt desc) and checkinRequests (linkId, createdAt desc)', () {
    final json = jsonDecode(read('firestore.indexes.json')) as Map<String, dynamic>;
    List<String> fieldsOf(String group) => [
      for (final i in json['indexes'] as List)
        if ((i as Map)['collectionGroup'] == group)
          for (final f in i['fields'] as List) '${(f as Map)['fieldPath']} ${f['order']}',
    ];
    expect(fieldsOf('checkins'), ['linkId ASCENDING', 'submittedAt DESCENDING']);
    expect(fieldsOf('checkinRequests'), ['linkId ASCENDING', 'createdAt DESCENDING']);
  });

  test('the rules deny by default and never open a path to everyone', () {
    final rules = read('firestore.rules');
    expect(rules, contains("rules_version = '2';"));
    expect(rules, isNot(contains(RegExp(r'if\s+true'))));
    expect(rules, contains('request.auth.uid == userId'));
    // Every allow statement is gated on the owner check (coach_access/{uid} and
    // profiles/{uid} name it uid; coachLinks use isLinkParty() and
    // linkUpdateAllowed(), which check the caller themselves; coach_access
    // closes list and write with `false`). The one other reader is the linked
    // coach: the users/ read rules (the synced collections, coachPrograms) end
    // in a `|| coachOf(userId)` branch, which is checked by the rules tests.
    final allows = RegExp(r'allow ([a-z, ]+):\s*if ([^;]+);').allMatches(rules).toList();
    expect(allows, isNotEmpty);
    for (final m in allows) {
      expect(m.group(2)!.trimLeft(), anyOf(startsWith('isOwner(userId)'), startsWith('isOwner(uid)'), startsWith('isLinkParty()'),
          startsWith('linkUpdateAllowed()'), 'false'),
          reason: m.group(0));
    }
    // Under users/, nothing but the owner writes: every create/update/delete
    // condition starts with isOwner( (or is false) and has no top-level `||`.
    final usersRules = rules.substring(rules.indexOf('match /users/{userId}/{collection}/{docId}'));
    var checkedWrites = 0;
    for (final m in allows) {
      final verbs = m.group(1)!;
      if (!RegExp(r'create|update|delete|write').hasMatch(verbs)) continue;
      if (!usersRules.contains(m.group(0)!)) continue;
      checkedWrites++;
      final cond = m.group(2)!.trim();
      expect(cond == 'false' || cond.startsWith('isOwner('), isTrue, reason: m.group(0));
      expect(cond.contains('||'), isFalse, reason: m.group(0));
    }
    expect(checkedWrites, greaterThanOrEqualTo(3));
  });
}
