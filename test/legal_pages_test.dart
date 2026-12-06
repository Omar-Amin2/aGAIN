// p9d: the privacy policy and account-deletion pages LegalLinks points at
// exist, are served from where firebase.json hosts them (cleanUrls, so
// /privacy is privacy.html), and say what their Markdown sources say.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/legal_links.dart';
import 'package:workout_tracker/config/pro_features.dart';

void main() {
  final sites = ((jsonDecode(File('firebase.json').readAsStringSync()) as Map)['hosting'] as List).cast<Map>();

  test('firebase.json hosts docs/site with clean URLs on againgym and the old default site', () {
    expect(sites.map((s) => s['site']), ['againgym', 'workout-tracker-csen1114']);
    expect(LegalLinks.host, 'againgym.web.app');
    for (final hosting in sites) {
      expect(hosting['public'], 'docs/site');
      expect(hosting['cleanUrls'], isTrue);
      // The same pages and the same AI connector routes on both addresses.
      expect(hosting['rewrites'], sites.first['rewrites']);
    }
  });

  for (final (link, name) in [(LegalLinks.privacyPolicy, 'privacy'), (LegalLinks.deleteAccount, 'delete-account'), (LegalLinks.support, 'support')]) {
    test('${link.path} is docs/site/$name.html, with every section of docs/legal/$name.md', () {
      expect(link.path, '/$name');
      final page = File('docs/site/$name.html').readAsStringSync();
      final source = File('docs/legal/$name.md').readAsStringSync();
      final headings = [
        for (final line in const LineSplitter().convert(source))
          if (line.startsWith('#')) line.replaceFirst(RegExp(r'^#+ '), '').replaceAll('&', '&amp;'),
      ];
      expect(headings, isNotEmpty);
      for (final h in headings) {
        expect(page, contains(h), reason: 'regenerate the page from its Markdown');
      }
      expect(page, contains('name="viewport"'), reason: 'readable on a phone');
    });
  }

  test('the published pages carry no draft notes or placeholders (launch, 12 Oct)', () {
    for (final name in ['privacy', 'delete-account', 'support']) {
      final page = File('docs/site/$name.html').readAsStringSync();
      expect(page, isNot(contains('Draft')), reason: name);
      expect(page, isNot(contains('CONTACT')), reason: name);
      expect(page, contains('againapp.support@gmail.com'), reason: name);
    }
  });

  // The free promise is published in the app, the terms and the listing,
  // and never moves once launched (roadmap §5.1): the terms say what
  // FreePromise says, word for word (audit B1-B3).
  test("the terms' What's free is the app's free promise, word for word", () {
    // Lines joined as they read: a list item's indented continuation lines,
    // and a paragraph's.
    final terms = File('docs/legal/terms.md')
        .readAsStringSync()
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'\n +'), ' ')
        .replaceAll(RegExp(r'(?<=\S)\n(?=[A-Za-z])'), ' ');
    expect(terms, contains('## ${FreePromise.headline}\n\n${FreePromise.intro}'));
    for (final (area, what) in FreePromise.areas) {
      expect(terms, contains('- **$area:** $what.'), reason: area);
    }
    for (final pledge in FreePromise.pledges) {
      expect(terms, contains('- $pledge'), reason: pledge);
    }
    final page = File('docs/site/terms.html').readAsStringSync();
    expect(page, contains(FreePromise.areas.last.$2), reason: 'regenerate the page from its Markdown');
  });

  test('the privacy policy names crash reports, OTA updates and AI apps', () {
    final page = File('docs/site/privacy.html').readAsStringSync();
    expect(page, contains('Crashlytics'));
    expect(page, contains('Shorebird'));
    expect(page, contains('AI apps'));
  });
}
