import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'ar_catalog.dart';
import 'ar_plurals.dart';

/// Settings › Language (P8 l10n, money.md §4.1).
enum AppLanguage {
  /// The phone's language: Arabic when it is Arabic, English otherwise.
  system,
  english,
  arabic;

  static AppLanguage fromName(String? name) =>
      values.where((l) => l.name == name).firstOrNull ?? AppLanguage.system;
}

/// The app's language now, for [tr], [plural]-style helpers and the
/// formatters. English is the source: every string in the code is the
/// English text, and Arabic is looked up by it ([arCatalog]); anything not
/// there yet shows in English rather than as a key.
///
/// Numbers stay in Western digits in Arabic too (as Egyptian gym apps and
/// plates show them), dates included ([DateFormat.useNativeDigitsByDefaultFor]).
abstract final class L10n {
  static bool _arabic = false;

  static bool get isArabic => _arabic;

  static Locale get locale => _arabic ? const Locale('ar') : const Locale('en');

  static const supportedLocales = [Locale('en'), Locale('ar')];

  /// Loads the date names of both languages; once, before the first frame.
  static Future<void> init() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('ar');
    DateFormat.useNativeDigitsByDefaultFor('ar', false);
  }

  /// Follows [language] ([system] reads [device], the phone's first locale).
  static void apply(AppLanguage language, {Locale? device}) {
    final phone = device ?? PlatformDispatcher.instance.locale;
    _arabic = switch (language) {
      AppLanguage.arabic => true,
      AppLanguage.english => false,
      AppLanguage.system => phone.languageCode == 'ar',
    };
    Intl.defaultLocale = _arabic ? 'ar' : 'en';
  }

  /// Back to English (tests).
  static void reset() {
    _arabic = false;
    Intl.defaultLocale = null;
  }
}

final _slot = RegExp(r'\{(\d+)\}');

/// [text] in the app's language, its `{0}`, `{1}`… filled from [args] in
/// order. The English text is the key: `tr('Rest {0}', [time])`.
String tr(String text, [List<Object?> args = const []]) {
  final t = L10n._arabic ? (arCatalog[text] ?? text) : text;
  if (args.isEmpty) return t;
  return t.replaceAllMapped(_slot, (m) {
    final i = int.parse(m[1]!);
    return i < args.length ? '${args[i]}' : m[0]!;
  });
}

/// "3 sets": [n] and [noun] counted in the app's language (Arabic's dual and
/// its 3–10 plural, [arPlural]).
String plural(int n, String noun) =>
    L10n._arabic ? arPlural(n, noun) : '$n ${n == 1 ? noun : _enPlurals[noun] ?? '${noun}s'}';

/// English nouns [plural] counts that don't just add an s.
const _enPlurals = {'entry': 'entries'};

/// The separator of a list in a sentence: ", " or Arabic's "، ".
String get listComma => L10n._arabic ? '، ' : ', ';

/// "A, B and C" in the app's language ("أ، ب و ج" in Arabic).
String listAnd(List<String> items) {
  if (items.isEmpty) return '';
  if (items.length == 1) return items.single;
  final and = L10n._arabic ? ' و' : ' and ';
  return '${items.sublist(0, items.length - 1).join(listComma)}$and${items.last}';
}

/// Muscle groups whose English word means something else on a button
/// ("Back": رجوع), in Arabic.
const _arMuscleGroups = {'Back': 'الظهر'};

/// A stored muscle group ("Chest", "Back") as the app shows it: [tr], except
/// where the English word is also a button's.
String trMuscle(String group) => L10n._arabic ? (_arMuscleGroups[group] ?? tr(group)) : group;

/// [text] kept left to right inside an Arabic line, as a number with a sign
/// after it reads: 5/3/1's "5+" (at least 5) is drawn "+5" otherwise
/// (F257). Each such token is isolated on its own, so a line of them keeps
/// its right-to-left order. Unchanged in English.
String ltrIsolate(String text) => L10n._arabic ? '\u2066$text\u2069' : text;

/// [text] without [ltrIsolate]'s marks: what a screen reader is handed.
String withoutBidiMarks(String text) => text.replaceAll(RegExp('[\u2066-\u2069]'), '');
