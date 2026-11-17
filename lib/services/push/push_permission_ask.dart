import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'push_messaging.dart';

/// Shows the OS notification prompt at most once per install, at a moment
/// that explains itself: right after a lifter accepts a coach, or when a
/// coach opens the invite sheet (coach-3). Never at launch, and never for
/// someone without a coach.
class PushPermissionAsk {
  PushPermissionAsk(this._prefs, this._messaging);

  final SharedPreferences _prefs;
  final PushMessaging _messaging;

  Future<PushPermission>? _asking;

  /// Shows the prompt when the OS would show it ([PushMessaging.askable]) and
  /// this install never asked ([PushMessaging.permissionAskedKey], set before
  /// the prompt so a crash or a second call can't ask again); the answer.
  /// Otherwise, or when the cloud is unavailable, the current state.
  Future<PushPermission> askOnce() => _asking ??= _run().whenComplete(() => _asking = null);

  Future<PushPermission> _run() async {
    try {
      if (_prefs.getBool(PushMessaging.permissionAskedKey) != true && await _messaging.askable()) {
        await _prefs.setBool(PushMessaging.permissionAskedKey, true);
        return await _messaging.requestPermission();
      }
      return await _messaging.permission();
    } on Object catch (e) {
      debugPrint('Notification prompt: $e');
      return PushPermission.notAsked;
    }
  }
}
