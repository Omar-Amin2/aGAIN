import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the files that make `https://againgym.web.app/c/CODE` open the app
/// (coach-3 T8): the hosting association files, the entitlements and the
/// manifest must keep naming the same team, bundle id, package and host.
void main() {
  String read(String path) => File(path).readAsStringSync();
  Object? json(String path) => jsonDecode(read(path));

  final team = RegExp(r'DEVELOPMENT_TEAM = (\w+);')
      .allMatches(read('ios/Runner.xcodeproj/project.pbxproj'))
      .map((m) => m.group(1)!)
      .toSet();
  final bundleId = RegExp(r'^APP_BUNDLE_ID = ([\w.]+)$', multiLine: true)
      .firstMatch(read('ios/AppIdentity.xcconfig'))!
      .group(1)!;
  final applicationId =
      RegExp(r'applicationId = "([^"]+)"').firstMatch(read('android/app/build.gradle.kts'))!.group(1)!;

  final aasa = json('docs/site/app-links/apple-app-site-association.json') as Map<String, dynamic>;
  final details = ((aasa['applinks'] as Map)['details'] as List).cast<Map<String, dynamic>>();

  test("AASA appIDs are the pbxproj DEVELOPMENT_TEAM + AppIdentity's bundle id", () {
    expect(team, hasLength(1), reason: 'one team signs every target');
    expect(details.expand((d) => (d['appIDs'] as List).cast<String>()).toSet(), {'${team.single}.$bundleId'});
  });

  test('AASA covers /c/* only', () {
    final components = details.expand((d) => (d['components'] as List).cast<Map<String, dynamic>>()).toList();
    expect(components, [
      {'/': '/c/*'},
    ]);
  });

  test("assetlinks names build.gradle's applicationId and every fingerprint is a SHA-256", () {
    final statements = (json('docs/site/app-links/assetlinks.json') as List).cast<Map<String, dynamic>>();
    expect(statements, hasLength(1));
    final s = statements.single;
    expect(s['relation'], ['delegate_permission/common.handle_all_urls']);
    final target = s['target'] as Map<String, dynamic>;
    expect(target['namespace'], 'android_app');
    expect(target['package_name'], applicationId);
    final print = RegExp(r'^([0-9A-F]{2}:){31}[0-9A-F]{2}$');
    for (final f in (target['sha256_cert_fingerprints'] as List).cast<String>()) {
      expect(f, matches(print));
    }
  });

  test('both hosting sites rewrite the three paths, set appAssociation NONE and serve them as JSON', () {
    final sites = ((json('firebase.json') as Map)['hosting'] as List).cast<Map<String, dynamic>>();
    expect(sites.map((s) => s['site']), containsAll(['againgym', 'workout-tracker-csen1114']));
    const want = {
      '/.well-known/apple-app-site-association': '/app-links/apple-app-site-association.json',
      '/apple-app-site-association': '/app-links/apple-app-site-association.json',
      '/.well-known/assetlinks.json': '/app-links/assetlinks.json',
    };
    for (final site in sites) {
      expect(site['appAssociation'], 'NONE', reason: '${site['site']}');
      final rewrites = (site['rewrites'] as List).cast<Map<String, dynamic>>();
      final sources = rewrites.map((r) => r['source']).toList();
      final invite = sources.indexOf('/c/**');
      for (final e in want.entries) {
        final at = sources.indexOf(e.key);
        expect(at, isNonNegative, reason: '${site['site']} ${e.key}');
        expect(at, lessThan(invite), reason: 'before /c/**');
        expect(rewrites[at]['destination'], e.value);
        final headers = (site['headers'] as List).cast<Map<String, dynamic>>();
        final served = headers.where((h) => h['source'] == e.key).toList();
        expect(served, hasLength(1), reason: '${site['site']} headers for ${e.key}');
        expect(served.single['headers'], [
          {'key': 'Content-Type', 'value': 'application/json'},
        ]);
      }
    }
  });

  test('the entitlements list applinks:againgym.web.app and aps-environment', () {
    final plist = read('ios/Runner/Runner.entitlements');
    expect(
      RegExp(r'<key>com\.apple\.developer\.associated-domains</key>\s*<array>\s*<string>applinks:againgym\.web\.app</string>\s*</array>')
          .hasMatch(plist),
      isTrue,
    );
    expect(plist, contains('<key>aps-environment</key>'));
  });

  test("the manifest's OpenFileActivity (not MainActivity) has an autoVerify filter for https://againgym.web.app/c/", () {
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    String activity(String name) =>
        RegExp('<activity\\s+android:name="\\.$name".*?</activity>', dotAll: true).firstMatch(manifest)!.group(0)!;
    final filters = RegExp(r'<intent-filter android:autoVerify="true">.*?</intent-filter>', dotAll: true)
        .allMatches(activity('OpenFileActivity'))
        .map((m) => m.group(0)!)
        .toList();
    expect(filters, hasLength(1));
    final f = filters.single;
    expect(f, contains('android.intent.action.VIEW'));
    expect(f, contains('android.intent.category.DEFAULT'));
    expect(f, contains('android.intent.category.BROWSABLE'));
    expect(f, contains('android:scheme="https"'));
    expect(f, contains('android:host="againgym.web.app"'));
    expect(f, contains('android:pathPrefix="/c/"'));
    // A second MainActivity in a mail app's task would run a second engine.
    expect(activity('MainActivity'), isNot(contains('android:scheme="https"')));
    expect(activity('MainActivity'), isNot(contains('autoVerify')));
  });
}
