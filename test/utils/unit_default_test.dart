// The weight unit a new lifter starts on (roadmap §4.5): lb for the United
// States, Liberia and Myanmar, unless the time zone is in Africa or Asia.
import 'dart:ui' show Locale;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/utils/unit_default.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('lb only for US, LR and MM, and never in an African or Asian time zone', () {
    const kg = WeightUnit.kg, lb = WeightUnit.lb;
    expect(UnitDefault.defaultFor(region: 'US', timeZone: 'America/New_York'), lb);
    expect(UnitDefault.defaultFor(region: 'us', timeZone: 'America/Chicago'), lb, reason: 'any case');
    expect(UnitDefault.defaultFor(region: 'LR', timeZone: 'Atlantic/Reykjavik'), lb);
    expect(UnitDefault.defaultFor(region: 'MM'), lb, reason: 'no time zone: the region decides');
    expect(UnitDefault.defaultFor(region: 'US', timeZone: 'Africa/Cairo'), kg,
        reason: 'an Egyptian phone in English (United States)');
    expect(UnitDefault.defaultFor(region: 'LR', timeZone: 'Africa/Monrovia'), kg);
    expect(UnitDefault.defaultFor(region: 'MM', timeZone: 'Asia/Yangon'), kg);
    expect(UnitDefault.defaultFor(region: 'EG', timeZone: 'Africa/Cairo'), kg);
    expect(UnitDefault.defaultFor(region: 'GB', timeZone: 'Europe/London'), kg);
    expect(UnitDefault.defaultFor(region: 'CA', timeZone: 'America/Toronto'), kg);
    expect(UnitDefault.defaultFor(), kg);
  });

  test('device() reads the time zone from the platform and survives without one', () async {
    const channel = MethodChannel('flutter_timezone');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    messenger.setMockMethodCallHandler(channel, (_) async => 'Africa/Cairo');
    expect(await UnitDefault.device(locale: const Locale('en', 'US')), WeightUnit.kg);
    messenger.setMockMethodCallHandler(channel, (_) async => 'America/Denver');
    expect(await UnitDefault.device(locale: const Locale('en', 'US')), WeightUnit.lb);
    messenger.setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: 'x'));
    expect(await UnitDefault.device(locale: const Locale('en', 'US')), WeightUnit.lb);
    expect(await UnitDefault.device(locale: const Locale('ar', 'EG')), WeightUnit.kg);
  });
}
