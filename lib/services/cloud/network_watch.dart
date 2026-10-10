import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Whether the phone has a network, and when that changes: the sync
/// controller syncs as soon as a connection comes back (money.md §3.7).
///
/// Only a hint. A Wi-Fi without internet reads as online, and the sync then
/// fails like any offline run; nothing is decided from this alone.
abstract class NetworkWatch {
  /// The current state; true when unknown, so a failing check never holds
  /// a sync back.
  Future<bool> isOnline();

  /// Each change: true when some network is back, false when there is none.
  Stream<bool> get changes;
}

/// [NetworkWatch] on `connectivity_plus`.
class ConnectivityNetworkWatch implements NetworkWatch {
  ConnectivityNetworkWatch([Connectivity? connectivity]) : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  static bool _online(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  @override
  Future<bool> isOnline() async {
    try {
      return _online(await _connectivity.checkConnectivity());
    } catch (e) {
      debugPrint('Connectivity check failed: $e');
      return true;
    }
  }

  @override
  Stream<bool> get changes => _connectivity.onConnectivityChanged
      .map(_online)
      .handleError((Object e) => debugPrint('Connectivity events failed: $e'))
      .distinct();
}

/// A [NetworkWatch] a test switches by hand ([online]).
class ManualNetworkWatch implements NetworkWatch {
  ManualNetworkWatch({bool online = true}) : _online = online;

  bool _online;
  final _changes = StreamController<bool>.broadcast();

  bool get online => _online;
  set online(bool value) {
    if (value == _online) return;
    _online = value;
    _changes.add(value);
  }

  @override
  Future<bool> isOnline() async => _online;

  @override
  Stream<bool> get changes => _changes.stream;

  Future<void> dispose() => _changes.close();
}
