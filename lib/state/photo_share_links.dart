import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/cloud/photo_sharing.dart';
import 'account_controller.dart';
import 'coach_gate.dart';
import 'coach_streams.dart';

/// Keeps the marks "shared with Coach" on this phone's photos true to the
/// server (coach-4): the server unshares every photo when a link ends, and
/// the eraser removes the records when Back up & sync is turned off, so the
/// phone drops the marks that no longer hold.
///
/// - [HasCoach]: the marks of any other link go ([PhotoSharing.forgetOtherLinks]).
/// - [NoCoach]: every mark goes.
/// - Never on [MyCoachLoading], [MyCoachError], or while [CoachGate] is off
///   or unsettled: an offline cold start must not wipe marks the server
///   still holds (it knows nothing yet), and with Coach off nothing here
///   runs at all.
/// - Back up & sync turned off while signed in (its eraser removed the
///   records): every mark goes. Signing out is not that: the records stay in
///   the account.
class PhotoShareLinks {
  /// Follows [coach] (the app's [myCoachStream]) when given; tests may call
  /// [follow] instead.
  PhotoShareLinks({
    required AccountController account,
    required CoachGate gate,
    required PhotoSharing sharing,
    Stream<MyCoach>? coach,
  }) : _account = account,
       _gate = gate,
       _sharing = sharing {
    _account.addListener(_onAccount);
    _gate.addListener(_onGate);
    _uid = _account.user?.uid;
    _hadBackup = _account.backupEnabled;
    _wasReady = _ready;
    _sub = coach?.listen(_fromStream);
  }

  final AccountController _account;
  final CoachGate _gate;
  final PhotoSharing _sharing;

  MyCoach _me = const MyCoachLoading();
  String? _uid;
  bool _hadBackup = false;
  bool _disposed = false;
  StreamSubscription<MyCoach>? _sub;

  /// Coach is on, settled, and an account is signed in: the only time an
  /// answer of [myCoachStream] means anything. Before that the stream says
  /// [NoCoach] only because it follows no one yet.
  bool get _ready => _gate.enabled && _gate.settled && _account.isSignedIn;
  bool _wasReady = false;

  /// What was last cleared for, so a notification that changes nothing
  /// does not run it again.
  Object? _cleared;

  /// The latest answer of [myCoachStream]. One that arrives while Coach is
  /// not ready is the stream's own placeholder and is dropped: only an
  /// answer delivered after the gate settled is acted on.
  void follow(MyCoach me) {
    _syncReady();
    _me = _ready ? me : const MyCoachLoading();
    _check();
  }

  /// Whether [myCoachStream] has started following this account. It says
  /// [NoCoach] while it follows no one, and on a cold start that placeholder
  /// can arrive just after the gate turns on; its answers count only from the
  /// [MyCoachLoading] it sends when it starts following.
  bool _started = false;

  void _fromStream(MyCoach me) {
    _syncReady();
    if (me is MyCoachLoading) _started = true;
    follow(_started ? me : const MyCoachLoading());
  }

  void _onGate() {
    _syncReady();
    _check();
  }

  /// Going to or from ready forgets the last answer: a new one is due.
  void _syncReady() {
    final ready = _ready;
    if (ready != _wasReady) {
      _wasReady = ready;
      _started = false;
      _me = const MyCoachLoading();
      _cleared = null;
    }
  }

  void _onAccount() {
    final uid = _account.user?.uid;
    if (uid != _uid) {
      // Another account: the last answer was for the one before.
      _uid = uid;
      _started = false;
      _me = const MyCoachLoading();
      _cleared = null;
    }
    _syncReady();
    final has = _account.backupEnabled;
    final turnedOff = _hadBackup &&
        !has &&
        _account.isSignedIn &&
        _account.consent == null &&
        _account.busy != AccountTask.signOut &&
        _account.busy != AccountTask.delete;
    _hadBackup = has;
    if (turnedOff) {
      _cleared = null;
      _clear(null);
    }
    _check();
  }

  void _check() {
    if (_disposed || !_ready) return;
    final active = switch (_me) {
      // A link of another account is a stale answer.
      HasCoach(:final link) when link.clientUid != _account.user?.uid => _unknown,
      HasCoach(:final link) => link.id,
      NoCoach() => null,
      MyCoachLoading() || MyCoachError() => _unknown,
    };
    if (identical(active, _unknown) || _cleared == (active ?? _none)) return;
    _cleared = active ?? _none;
    _clear(active as String?);
  }

  static const _unknown = Object();
  static const _none = Object();

  void _clear(String? activeLinkId) {
    unawaited(_sharing.forgetOtherLinks(activeLinkId).catchError((Object e) {
      debugPrint('Photo shares: could not clear the marks: $e');
    }));
  }

  void dispose() {
    _disposed = true;
    _account.removeListener(_onAccount);
    _gate.removeListener(_onGate);
    unawaited(_sub?.cancel());
  }
}
