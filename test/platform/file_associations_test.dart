import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';
import 'package:workout_tracker/services/opened_files.dart';
import 'package:workout_tracker/services/routine_share.dart';

/// Opening a `.wtroutine` or `.wtbackup` from Files or a chat app (P7): the
/// native half no Dart test runs, read from the files, so a merge or a
/// Flutter upgrade that drops a line fails here rather than on a phone.
void main() {
  final manifest = _uncommented(File('android/app/src/main/AndroidManifest.xml').readAsStringSync());
  const kotlin = 'android/app/src/main/kotlin/com/csen1114/workout_tracker';
  final mainActivity = File('$kotlin/MainActivity.kt').readAsStringSync();
  final openFileActivity = File('$kotlin/OpenFileActivity.kt').readAsStringSync();
  final plist = _Plist.parse(File('ios/Runner/Info.plist').readAsStringSync());
  final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
  final sceneDelegate = File('ios/Runner/SceneDelegate.swift').readAsStringSync();

  group('Android', () {
    /// [name]'s `<activity>` element: its attributes and its body.
    ({Map<String, String> attributes, String body}) activity(String name) {
      for (final m in RegExp(r'<activity\b([^>]*)>(.*?)</activity>', dotAll: true).allMatches(manifest)) {
        final attributes = _attributes(m.group(1)!);
        if (attributes['name'] == name) return (attributes: attributes, body: m.group(2)!);
      }
      throw StateError('no activity $name');
    }

    /// The VIEW filters in [body], each as its categories and its data
    /// elements' attributes.
    List<({List<String> categories, List<Map<String, String>> data})> viewFilters(String body) => [
          for (final f in RegExp(r'<intent-filter>(.*?)</intent-filter>', dotAll: true).allMatches(body))
            if (f.group(1)!.contains('<action android:name="android.intent.action.VIEW"/>'))
              (
                categories: [
                  for (final c in RegExp(r'<category\b([^>]*)/>').allMatches(f.group(1)!))
                    _attributes(c.group(1)!)['name']!,
                ],
                data: [
                  for (final d in RegExp(r'<data\b([^>]*)/>').allMatches(f.group(1)!)) _attributes(d.group(1)!),
                ],
              ),
        ];

    test('OpenFileActivity opens both files by name, with a type or without', () {
      final filters = viewFilters(activity('.OpenFileActivity').body);
      for (final ext in [SharedRoutine.extension, BackupFormat.extension]) {
        final byName = filters.where((f) => f.data.any((d) => d['pathPattern'] == '.*\\\\$ext'));
        expect(byName, hasLength(2), reason: '$ext: one filter with a type, one without');
        expect(byName.where((f) => f.data.any((d) => d['mimeType'] == '*/*')), hasLength(1));
        for (final f in byName) {
          expect(f.data.map((d) => d['scheme']).whereType<String>(), containsAll(['content', 'file']));
          expect(f.data.any((d) => d['host'] == '*'), isTrue, reason: 'pathPattern needs a host');
          // A name with another dot before the extension, too.
          expect(f.data.any((d) => d['pathPattern'] == '.*\\\\..*\\\\$ext'), isTrue);
        }
      }
    });

    test('and by the types they are shared as, where a chat app hides the name', () {
      final filters = viewFilters(activity('.OpenFileActivity').body);
      final byType = filters.where((f) => f.data.every((d) => d['pathPattern'] == null)).single;
      // A CSV's too (F137): a Strong or Hevy export opens in the import.
      expect(byType.data.map((d) => d['mimeType']).whereType<String>(), unorderedEquals([
        'application/octet-stream', SharedRoutine.mimeType, BackupFormat.mimeType, 'text/csv',
        'text/comma-separated-values',
      ]));
      expect(byType.data.map((d) => d['scheme']).whereType<String>(), ['content']);
      for (final f in filters) {
        expect(f.categories, contains('android.intent.category.DEFAULT'), reason: 'implicit intents need it');
      }
    });

    test("Strong's and Hevy's share sheets list the app for a CSV, and the stream goes on as if opened",
        () {
      final body = activity('.OpenFileActivity').body;
      final send = [
        for (final f in RegExp(r'<intent-filter>(.*?)</intent-filter>', dotAll: true).allMatches(body))
          if (f.group(1)!.contains('<action android:name="android.intent.action.SEND"/>')) f.group(1)!,
      ].single;
      expect(send, contains('android.intent.category.DEFAULT'));
      expect(
          [for (final d in RegExp(r'<data\b([^>]*)/>').allMatches(send)) _attributes(d.group(1)!)['mimeType']],
          unorderedEquals(['text/csv', 'text/comma-separated-values']),
          reason: 'not text/plain: every text file would list the app');
      // Without this the share sheet would list the app and the tap do nothing.
      expect(openFileActivity, contains('Intent.ACTION_SEND -> sharedStream(from)'));
      expect(openFileActivity, contains('getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)'));
      expect(openFileActivity, contains('Intent(Intent.ACTION_VIEW)'), reason: 'forwarded as a VIEW');
    });

    test('a file never starts a second MainActivity in the other app\'s task', () {
      final trampoline = activity('.OpenFileActivity').attributes;
      expect(trampoline['exported'], 'true');
      expect(trampoline['taskAffinity'], '');
      expect(trampoline['excludeFromRecents'], 'true');
      expect(trampoline['noHistory'], 'true');
      expect(trampoline['theme'], '@android:style/Theme.NoDisplay', reason: 'it shows nothing');
      expect(viewFilters(activity('.MainActivity').body), isEmpty, reason: 'only the trampoline has them');
      // Forwarded to the app's own task, with the read grant, and gone.
      expect(openFileActivity, contains('setClass(this@OpenFileActivity, MainActivity::class.java)'));
      for (final flag in [
        'FLAG_ACTIVITY_NEW_TASK',
        'FLAG_ACTIVITY_CLEAR_TOP',
        'FLAG_ACTIVITY_SINGLE_TOP',
        'FLAG_GRANT_READ_URI_PERMISSION',
      ]) {
        expect(openFileActivity, contains('Intent.$flag'), reason: flag);
      }
      expect(openFileActivity, contains('clipData = from.clipData'));
      expect(RegExp(r'finish\(\)\s*\}\s*\}\s*$').hasMatch(openFileActivity), isTrue,
          reason: 'finished in onCreate, as Theme.NoDisplay needs');
    });

    test("MainActivity is single-top, and Flutter's deep linking is off", () {
      final main = activity('.MainActivity');
      expect(main.attributes['launchMode'], 'singleTop', reason: 'onNewIntent gets later files');
      final meta = {
        for (final m in RegExp(r'<meta-data\b([^>]*)/>', dotAll: true).allMatches(main.body))
          _attributes(m.group(1)!)['name']: _attributes(m.group(1)!)['value'],
      };
      expect(meta['flutter_deeplinking_enabled'], 'false',
          reason: "an opened file isn't also pushed as a route");
    });

    test('MainActivity hands files to the Dart channel, now and while running', () {
      expect(mainActivity, contains('"${PlatformOpenedFiles.channel.name}"'));
      expect(mainActivity, contains('"${PlatformOpenedFiles.takeMethod}"'));
      expect(mainActivity, contains('"${PlatformOpenedFiles.openMethod}"'));
      expect(mainActivity, contains('override fun onNewIntent(intent: Intent)'));
      expect(mainActivity, contains('Intent.ACTION_VIEW'));
      expect(mainActivity, contains('FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY'), reason: 'not again from Recents');
      expect(mainActivity, contains('restored = savedInstanceState != null'),
          reason: 'not again after a recreation');
      expect(mainActivity, contains('OpenableColumns.DISPLAY_NAME'));
      // Copied into the temporary folder Dart deletes it from, never read
      // on the main thread, and no bigger than a backup can be.
      expect(mainActivity, contains('activity.cacheDir'));
      expect(mainActivity, contains('Executors.newSingleThreadExecutor()'));
      expect(mainActivity, contains('1024L * 1024 * 1024'));
      expect(BackupFormat.maxTotalBytes, 1024 * 1024 * 1024);
      expect(mainActivity, contains('"too_large"'));
      expect(mainActivity, contains('"unreadable"'));
    });
    test("the copy's own name is short, whatever the display name", () {
      // A display name can pass the 255 bytes a file name may have, and the
      // copy would fail; Dart reads the name from the message, not the copy.
      expect(mainActivity, contains('File(folder, copyName(name))'));
      final m = RegExp(r'"file" \+ \(Regex\("(.+?)"\)').firstMatch(mainActivity);
      expect(m, isNotNull, reason: 'copyName keeps only a short extension');
      final ext = RegExp(m!.group(1)!.replaceAll(r'\\', '\\'));
      String copyName(String name) => 'file${ext.firstMatch(name)?.group(0) ?? ''}';
      final long = '${'训练计划' * 23}${SharedRoutine.extension}';
      expect(utf8.encode(long).length, greaterThan(255));
      expect(copyName(long), 'file.wtroutine');
      expect(copyName('Phone.WTBACKUP'), 'file.WTBACKUP');
      expect(copyName('DOC-20261010-WA0003'), 'file', reason: 'no extension: told by content');
      expect(copyName('a.${'x' * 40}'), 'file');
    });
  });

  group('iOS', () {
    test('declares both types, exported, with their extensions', () {
      final types = {
        for (final t in (plist['UTExportedTypeDeclarations'] as List).cast<Map<String, Object?>>())
          t['UTTypeIdentifier']: t,
      };
      for (final (id, ext) in [
        ('com.againgym.app.routine', SharedRoutine.extension),
        ('com.againgym.app.backup', BackupFormat.extension),
      ]) {
        final type = types[id]!;
        final tags = type['UTTypeTagSpecification']! as Map<String, Object?>;
        expect(tags['public.filename-extension'], [ext.substring(1)], reason: id);
        expect(type['UTTypeDescription'], isA<String>());
      }
      expect(types['com.againgym.app.routine']!['UTTypeConformsTo'], ['public.json']);
      expect(types['com.againgym.app.backup']!['UTTypeConformsTo'], ['public.data'],
          reason: 'not public.zip-archive: Files would offer to unpack a backup instead of opening it here');
    });

    test('opens them as their owner, as copies, with deep linking off', () {
      final docs = (plist['CFBundleDocumentTypes'] as List).cast<Map<String, Object?>>();
      expect([for (final d in docs) d['LSItemContentTypes']], [
        ['com.againgym.app.routine'],
        ['com.againgym.app.backup'],
        // A Strong or Hevy export (F137): offered, never claimed.
        ['public.comma-separated-values-text'],
      ]);
      for (final d in docs) {
        final csv = (d['LSItemContentTypes']! as List).contains('public.comma-separated-values-text');
        expect(d['LSHandlerRank'], csv ? 'Alternate' : 'Owner', reason: 'ours are owned, CSV only offered');
        expect(d['CFBundleTypeRole'], 'Viewer');
      }
      expect(plist['LSSupportsOpeningDocumentsInPlace'], isFalse);
      expect(plist['FlutterDeepLinkingEnabled'], isFalse);
      // Google sign-in's URL scheme is untouched.
      expect(plist['CFBundleURLTypes'], isNotEmpty);
    });

    test('the scene hands opened URLs to the channel, at launch and while running', () {
      expect(sceneDelegate, contains('connectionOptions.urlContexts'));
      expect(sceneDelegate, contains('openURLContexts URLContexts: Set<UIOpenURLContext>'));
      expect(RegExp(r'openFiles\.receive\(context\.url\)').allMatches(sceneDelegate), hasLength(2));
      expect(appDelegate, contains('name: "${PlatformOpenedFiles.channel.name}"'));
      expect(appDelegate, contains('"${PlatformOpenedFiles.takeMethod}"'));
      expect(appDelegate, contains('"${PlatformOpenedFiles.openMethod}"'));
      expect(appDelegate, contains('guard url.isFileURL'), reason: 'other URLs are left alone');
      expect(appDelegate, contains('.cachesDirectory'), reason: "Dart's temporary folder on iOS");
      expect(appDelegate, contains('Inbox'), reason: "iOS's copy leaves Documents");
      // One serial queue: the launch's clean-up can't remove a file opened
      // at launch.
      expect(appDelegate, contains('DispatchQueue(label: "workout_tracker.open_file"'));
      expect(appDelegate, isNot(contains('DispatchQueue.global')));
    });
  });
}

/// [xml] without its comments.
String _uncommented(String xml) => xml.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

/// An element's `android:` attributes by local name.
Map<String, String> _attributes(String raw) => {
      for (final m in RegExp(r'android:(\w+)="([^"]*)"').allMatches(raw)) m.group(1)!: m.group(2)!,
    };

/// Just enough of a property list reader for Info.plist: dicts, arrays,
/// strings, booleans and integers.
class _Plist {
  _Plist._(String xml)
      : _tokens = RegExp(r'<(/?)(\w+)(?:\s[^>]*?)?(/?)>|([^<]+)')
            .allMatches(_uncommented(xml)
                .replaceAll(RegExp(r'<\?xml.*?\?>|<!DOCTYPE.*?>', dotAll: true), ''))
            .where((m) => m.group(4) == null || m.group(4)!.trim().isNotEmpty)
            .toList();

  static Map<String, Object?> parse(String xml) {
    final p = _Plist._(xml);
    p._expectOpen('plist');
    final root = p._value();
    p._expectClose('plist');
    return root! as Map<String, Object?>;
  }

  final List<RegExpMatch> _tokens;
  var _at = 0;

  RegExpMatch get _next => _tokens[_at++];

  void _expectOpen(String tag) {
    final t = _next;
    if (t.group(2) != tag || t.group(1) != '') throw FormatException('expected <$tag>, got ${t[0]}');
  }

  void _expectClose(String tag) {
    final t = _next;
    if (t.group(2) != tag || t.group(1) != '/') throw FormatException('expected </$tag>, got ${t[0]}');
  }

  String _text(String tag) {
    if (_tokens[_at].group(4) == null) {
      _expectClose(tag);
      return '';
    }
    final text = _next.group(4)!;
    _expectClose(tag);
    return text;
  }

  Object? _value() {
    final t = _next;
    final tag = t.group(2);
    final selfClosing = t.group(3) == '/';
    switch (tag) {
      case 'true':
      case 'false':
        if (!selfClosing) _expectClose(tag!);
        return tag == 'true';
      case 'string':
        return selfClosing ? '' : _text('string');
      case 'integer':
        return int.parse(_text('integer').trim());
      case 'array':
        final list = <Object?>[];
        if (selfClosing) return list;
        while (_tokens[_at].group(1) != '/') {
          list.add(_value());
        }
        _expectClose('array');
        return list;
      case 'dict':
        final map = <String, Object?>{};
        if (selfClosing) return map;
        while (_tokens[_at].group(1) != '/') {
          _expectOpen('key');
          final key = _text('key');
          map[key] = _value();
        }
        _expectClose('dict');
        return map;
    }
    throw FormatException('unexpected ${t[0]}');
  }
}
