// p9d: the privacy policy and account-deletion pages LegalLinks points at
// exist, are served from where firebase.json hosts them (cleanUrls, so
// /privacy is privacy.html), and say what their Markdown sources say.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/legal_links.dart';

void main() {
  final hosting = (jsonDecode(File('firebase.json').readAsStringSync()) as Map)['hosting'] as Map;

  test('firebase.json hosts docs/site with clean URLs', () {
    expect(hosting['public'], 'docs/site');
    expect(hosting['cleanUrls'], isTrue);
  });

  for (final (link, name) in [(LegalLinks.privacyPolicy, 'privacy'), (LegalLinks.deleteAccount, 'delete-account')]) {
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
}
