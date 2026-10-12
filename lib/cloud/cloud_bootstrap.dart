import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';
import '../services/crash_reports.dart';

enum CloudStatus { idle, starting, ready, unavailable }

/// Starts Firebase without ever holding up launch.
///
/// The app is offline-first: SQLite is the source of truth and every screen
/// works without the cloud. So Firebase is started in the background, and a
/// failure (no config for this platform, a broken plist, a hang) only means
/// the optional cloud features stay off for this launch. Nothing here needs
/// the network; `Firebase.initializeApp` reads the bundled config.
///
/// Code that talks to Firebase (accounts, sync) awaits [ready] first and
/// treats `false` as "signed out, no sync".
class CloudBootstrap {
  CloudBootstrap({
    Future<void> Function()? initialize,
    this.timeout = const Duration(seconds: 10),
  }) : _initialize = initialize ?? initializeFirebase;

  final Future<void> Function() _initialize;

  /// How long [ready] waits before reporting the cloud as unavailable.
  final Duration timeout;

  CloudStatus _status = CloudStatus.idle;
  Object? _error;
  Future<bool>? _started;

  /// The initialisation itself, while it hasn't finished (it can outlive a
  /// timed-out [start]).
  Future<void>? _initializing;

  CloudStatus get status => _status;
  bool get isReady => _status == CloudStatus.ready;

  /// Why the cloud is unavailable, for logs and diagnostics.
  Object? get error => _error;

  /// Begins initialisation once; later calls return the same future.
  /// Completes with whether Firebase is usable. Never throws.
  Future<bool> start() => _started ??= _run();

  /// Whether Firebase is usable, starting it if nobody has yet. A start that
  /// timed out but finished later still counts.
  Future<bool> get ready async => await start() || isReady;

  /// Tries again after [CloudStatus.unavailable] (the account screen's "Try
  /// again"). A start that failed is run again (`Firebase.initializeApp` may
  /// be called again after a failure); one that is still running is waited
  /// for again. Never throws.
  Future<bool> retry() {
    if (isReady) return Future.value(true);
    final running = _initializing;
    if (running != null) {
      return _started = _wait(running);
    }
    return _started = _run();
  }

  Future<bool> _run() {
    _status = CloudStatus.starting;
    late final Future<void> init;
    init = Future.sync(_initialize)
        .then<void>(
          (_) {
            _status = CloudStatus.ready;
            _error = null;
          },
          onError: (Object e, StackTrace st) {
            _status = CloudStatus.unavailable;
            _error = e;
            debugPrint('Cloud unavailable: $e');
          },
        )
        .whenComplete(() {
          if (identical(_initializing, init)) _initializing = null;
        });
    _initializing = init;
    return _wait(init);
  }

  Future<bool> _wait(Future<void> init) async {
    try {
      await init.timeout(timeout);
    } on TimeoutException catch (e) {
      // Keep going in the background; a late success flips the status.
      if (_status == CloudStatus.starting) {
        _status = CloudStatus.unavailable;
        _error = e;
        debugPrint('Cloud start timed out after $timeout');
      }
    }
    return isReady;
  }

  /// The real start-up: Firebase from the generated options, then Firestore
  /// settings, which must be set before the first Firestore call.
  static Future<void> initializeFirebase() async {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    // SQLite is the source of truth and the sync outbox already makes writes
    // durable, so Firestore's own offline cache would only hold a second copy
    // of the user's data on the phone (money.md §3.5).
    FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: false);
    await CrashReports.install();
  }
}
