import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import '../l10n/l10n.dart';

/// The day weeks start on, for History's week groups, Trends' weekly
/// volume, weekly goals and Home's "this week". Stored as a
/// [DateTime.weekday] number.
class WeekStart {
  WeekStart._();

  /// What Settings offers, in the order it shows them.
  static const options = [DateTime.saturday, DateTime.sunday, DateTime.monday];

  /// Monday, the ISO week and the app's week before the setting existed.
  static const fallback = DateTime.monday;

  /// Regions whose weeks start on Saturday (CLDR `weekData`, plus the
  /// Maldives, whose Friday start isn't offered).
  static const _saturdayRegions = {
    'AE', 'AF', 'BH', 'DJ', 'DZ', 'EG', 'IQ', 'IR', 'JO', 'KW', 'LY', 'MV', 'OM',
    'QA', 'SD', 'SY',
  };

  /// Regions whose weeks start on Sunday (CLDR `weekData`).
  static const _sundayRegions = {
    'AG', 'AS', 'BD', 'BR', 'BS', 'BT', 'BW', 'BZ', 'CA', 'CN', 'CO', 'DM', 'DO',
    'ET', 'GT', 'GU', 'HK', 'HN', 'ID', 'IL', 'IN', 'JM', 'JP', 'KE', 'KH', 'KR',
    'LA', 'MH', 'MM', 'MO', 'MT', 'MX', 'MZ', 'NI', 'NP', 'PA', 'PE', 'PH', 'PK',
    'PR', 'PT', 'PY', 'SA', 'SG', 'SV', 'TH', 'TT', 'TW', 'UM', 'US', 'VE', 'VI',
    'WS', 'YE', 'ZA', 'ZW',
  };

  /// The default before the lifter picks one. A phone in Egypt's time zone
  /// starts on Saturday whatever its language: many Egyptian phones run in
  /// English (United States), whose Sunday start would be wrong there.
  /// Otherwise the locale's region decides, and Monday covers the rest.
  static int defaultFor({String? timeZone, String? region}) {
    if (timeZone == 'Africa/Cairo') return DateTime.saturday;
    final r = region?.toUpperCase();
    if (r == null || r.isEmpty) return fallback;
    if (_saturdayRegions.contains(r)) return DateTime.saturday;
    if (_sundayRegions.contains(r)) return DateTime.sunday;
    return fallback;
  }

  /// [defaultFor] this phone: its time zone (IANA id from the platform) and
  /// its first locale. Never throws; anything it can't read is left out.
  static Future<int> deviceDefault({Locale? locale}) async {
    String? zone;
    try {
      zone = (await FlutterTimezone.getLocalTimezone()).identifier;
    } catch (e) {
      debugPrint('Week start: no time zone ($e)');
    }
    final l = locale ?? PlatformDispatcher.instance.locale;
    return defaultFor(timeZone: zone, region: l.countryCode);
  }

  /// [weekday] is one of [options], so a stored value from a newer build (or
  /// hand-edited prefs) falls back instead of breaking the week maths.
  static bool isValid(Object? weekday) => options.contains(weekday);

  static String label(int weekday) => switch (weekday) {
        DateTime.saturday => tr('Saturday'),
        DateTime.sunday => tr('Sunday'),
        DateTime.monday => tr('Monday'),
        DateTime.tuesday => tr('Tuesday'),
        DateTime.wednesday => tr('Wednesday'),
        DateTime.thursday => tr('Thursday'),
        _ => tr('Friday'),
      };

  /// Three letters, for the segmented control on narrow phones.
  static String shortLabel(int weekday) => label(weekday).substring(0, 3);
}
