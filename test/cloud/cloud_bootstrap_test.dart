import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/cloud/cloud_bootstrap.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a successful start reports ready', () async {
    final cloud = CloudBootstrap(initialize: () async {});
    expect(cloud.status, CloudStatus.idle);

    expect(await cloud.start(), isTrue);
    expect(cloud.status, CloudStatus.ready);
    expect(cloud.isReady, isTrue);
    expect(cloud.error, isNull);
    expect(await cloud.ready, isTrue);
  });

  test('a failing start never throws and leaves the cloud off', () async {
    final cloud = CloudBootstrap(initialize: () async => throw StateError('bad plist'));

    expect(await cloud.start(), isFalse);
    expect(cloud.status, CloudStatus.unavailable);
    expect(cloud.error, isA<StateError>());
    expect(await cloud.ready, isFalse);
  });

  test('a synchronous throw is caught too', () async {
    final cloud = CloudBootstrap(initialize: () => throw UnsupportedError('no options'));

    expect(await cloud.start(), isFalse);
    expect(cloud.error, isA<UnsupportedError>());
  });

  test('start runs the initializer once', () async {
    var calls = 0;
    final cloud = CloudBootstrap(initialize: () async => calls++);

    final results = await Future.wait([cloud.start(), cloud.start(), cloud.ready]);
    expect(results, [true, true, true]);
    expect(calls, 1);
  });

  test('a hang times out, and a late success still counts', () async {
    final done = Completer<void>();
    final cloud = CloudBootstrap(
      initialize: () => done.future,
      timeout: const Duration(milliseconds: 10),
    );

    expect(await cloud.start(), isFalse);
    expect(cloud.status, CloudStatus.unavailable);
    expect(cloud.error, isA<TimeoutException>());

    done.complete();
    await Future<void>.delayed(Duration.zero);
    expect(cloud.status, CloudStatus.ready);
    expect(cloud.error, isNull);
    expect(await cloud.ready, isTrue);
  });

  test('a hang that later fails stays unavailable', () async {
    final done = Completer<void>();
    final cloud = CloudBootstrap(
      initialize: () => done.future,
      timeout: const Duration(milliseconds: 10),
    );

    expect(await cloud.start(), isFalse);
    done.completeError(StateError('late failure'));
    await Future<void>.delayed(Duration.zero);
    expect(cloud.status, CloudStatus.unavailable);
    expect(cloud.error, isA<StateError>());
    expect(await cloud.ready, isFalse);
  });

  test('Try again runs a failed start again', () async {
    var calls = 0;
    final cloud = CloudBootstrap(
      initialize: () async {
        if (++calls == 1) throw StateError('first launch without a connection to the plugin');
      },
    );
    expect(await cloud.start(), isFalse);
    expect(await cloud.ready, isFalse, reason: 'ready alone never retries');
    expect(calls, 1);

    expect(await cloud.retry(), isTrue);
    expect(calls, 2);
    expect(cloud.status, CloudStatus.ready);
    expect(await cloud.ready, isTrue);
    expect(await cloud.retry(), isTrue);
    expect(calls, 2, reason: 'nothing to retry once ready');
  });

  test('Try again during a slow start waits for it instead of starting twice', () async {
    var calls = 0;
    final done = Completer<void>();
    final cloud = CloudBootstrap(
      initialize: () {
        calls++;
        return done.future;
      },
      timeout: const Duration(milliseconds: 10),
    );
    expect(await cloud.start(), isFalse);
    final again = cloud.retry();
    done.complete();
    expect(await again, isTrue);
    expect(calls, 1);
  });

  test('the real initializer fails safely where Firebase has no native side', () async {
    // The test host has no Firebase plugin, like a broken install would.
    final cloud = CloudBootstrap();

    expect(await cloud.start(), isFalse);
    expect(cloud.status, CloudStatus.unavailable);
    expect(cloud.error, isNotNull);
  });
}
