import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'rest_sounds.dart';

/// The rest-over tone played by the app itself (iOS), so it sounds with the
/// ring/silent switch on silent, where iOS mutes a notification's sound
/// (owner, 18 Oct). Over the lifter's music it ducks it, never stops it.
/// [RestAlertService] arms it with each end alert and posts that alert
/// without a sound while it is armed.
abstract class RestTone {
  /// Plays [sound] at [endsAt], and vibrates if [vibrate]. True once the
  /// app can (its audio session is up); false when it can't, and the alert
  /// keeps its own sound.
  Future<bool> arm({required DateTime endsAt, required RestSound sound, required bool vibrate});

  /// No tone. One already playing plays to its end.
  Future<void> disarm();
}

/// [RestTone] on Runner's `RestToneChannel` (ios/Runner/AppDelegate.swift).
class MethodChannelRestTone implements RestTone {
  MethodChannelRestTone([MethodChannel? channel]) : _channel = channel ?? const MethodChannel('workout_tracker/rest_tone');

  final MethodChannel _channel;

  @override
  Future<bool> arm({required DateTime endsAt, required RestSound sound, required bool vibrate}) async {
    final file = sound.iosFile;
    if (file == null) return false;
    try {
      return await _channel.invokeMethod<bool>('arm', {
            'endsAt': endsAt.millisecondsSinceEpoch,
            'file': file,
            'vibrate': vibrate,
          }) ??
          false;
    } on MissingPluginException {
      // The notification plugin's own engine (a lock-screen button handled
      // in the background isolate) has no such channel.
      return false;
    } catch (e) {
      debugPrint('Couldn\'t arm the rest tone: $e');
      return false;
    }
  }

  @override
  Future<void> disarm() async {
    try {
      await _channel.invokeMethod<void>('disarm');
    } on MissingPluginException {
      // As in [arm].
    } catch (e) {
      debugPrint('Couldn\'t disarm the rest tone: $e');
    }
  }
}
