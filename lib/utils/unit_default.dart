import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

import 'units.dart';

/// The weight unit a new lifter starts on, before they pick one (the plan
/// page's kg | lb, roadmap §4.5).
abstract final class UnitDefault {
  /// The regions that weigh in pounds: the United States, Liberia and
  /// Myanmar.
  static const poundRegions = {'US', 'LR', 'MM'};

  /// lb when the locale's region is one of [poundRegions] and the time
  /// zone isn't in Africa or Asia; kg otherwise. Many phones in Egypt run
  /// in English (United States), and a gym there is in kg: the time zone
  /// (`Africa/Cairo`) tells them apart. An unknown time zone leaves the
  /// region to decide.
  static WeightUnit defaultFor({String? region, String? timeZone}) {
    final r = region?.toUpperCase();
    if (r == null || !poundRegions.contains(r)) return WeightUnit.kg;
    final zone = timeZone ?? '';
    if (zone.startsWith('Africa/') || zone.startsWith('Asia/')) return WeightUnit.kg;
    return WeightUnit.lb;
  }

  /// [defaultFor] this phone: its first locale and its time zone (IANA id
  /// from the platform). Never throws; a time zone it can't read is left
  /// out.
  static Future<WeightUnit> device({Locale? locale}) async {
    String? zone;
    try {
      zone = (await FlutterTimezone.getLocalTimezone()).identifier;
    } catch (e) {
      debugPrint('Unit default: no time zone ($e)');
    }
    final l = locale ?? PlatformDispatcher.instance.locale;
    return defaultFor(region: l.countryCode, timeZone: zone);
  }
}
