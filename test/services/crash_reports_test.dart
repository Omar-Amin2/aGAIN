import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/crash_reports.dart';

class _FakeRecorder implements CrashRecorder {
  bool? enabled;
  final flutter = <(FlutterErrorDetails, bool)>[];
  final errors = <(Object, bool)>[];

  @override
  Future<void> setEnabled(bool enabled) async => this.enabled = enabled;

  @override
  Future<void> recordFlutterError(FlutterErrorDetails details, {required bool fatal}) async =>
      flutter.add((details, fatal));

  @override
  Future<void> recordError(Object error, StackTrace stack, {required bool fatal}) async => errors.add((error, fatal));
}

void main() {
  late FlutterExceptionHandler? flutterBefore;
  late ErrorCallback? platformBefore;

  setUp(() {
    flutterBefore = FlutterError.onError;
    platformBefore = PlatformDispatcher.instance.onError;
  });
  tearDown(() {
    FlutterError.onError = flutterBefore;
    PlatformDispatcher.instance.onError = platformBefore;
  });

  test('turned off (debug builds): collection off and the handlers untouched', () async {
    final r = _FakeRecorder();
    final handler = FlutterError.onError;
    await CrashReports.install(recorder: r, enabled: false);
    expect(r.enabled, isFalse);
    expect(FlutterError.onError, same(handler));
  });

  test('a Flutter error is reported, and the handler from before still runs', () async {
    final r = _FakeRecorder();
    final seen = <FlutterErrorDetails>[];
    FlutterError.onError = seen.add;
    await CrashReports.install(recorder: r, enabled: true);
    expect(r.enabled, isTrue);

    final loud = FlutterErrorDetails(exception: StateError('boom'));
    final quiet = FlutterErrorDetails(exception: StateError('image'), silent: true);
    FlutterError.onError!(loud);
    FlutterError.onError!(quiet);

    expect(seen, [loud, quiet]);
    expect(r.flutter.map((e) => e.$2), [true, false]);
  });

  test('a handled problem (a billing step that failed) is recorded as non-fatal once installed', () async {
    final r = _FakeRecorder();
    await CrashReports.install(recorder: r, enabled: true);
    CrashReports.recordNonFatal(StateError('purchase: network'));
    await pumpEventQueue();
    expect(r.errors.single.$2, isFalse);
    expect('${r.errors.single.$1}', contains('purchase: network'));
  });

  test('an uncaught async error is reported as fatal and counts as handled', () async {
    final r = _FakeRecorder();
    PlatformDispatcher.instance.onError = null;
    await CrashReports.install(recorder: r, enabled: true);

    final handled = PlatformDispatcher.instance.onError!(StateError('async'), StackTrace.empty);
    expect(handled, isTrue);
    expect(r.errors.single.$2, isTrue);
  });
}
