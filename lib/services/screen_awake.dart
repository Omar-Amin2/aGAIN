import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Turns the phone's "keep the screen on" flag on or off, behind an
/// interface so tests can record it instead (hevy-reference H22).
abstract class ScreenAwake {
  Future<void> setOn(bool on);
}

/// [ScreenAwake] through `wakelock_plus`: Android's `FLAG_KEEP_SCREEN_ON`
/// on the activity's window and iOS's `isIdleTimerDisabled`. Both only
/// act while the app is in front and need no permission. Never throws.
class WakelockScreenAwake implements ScreenAwake {
  const WakelockScreenAwake();

  @override
  Future<void> setOn(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (e) {
      debugPrint('Couldn\'t ${on ? 'keep the screen on' : 'let the screen sleep'}: $e');
    }
  }
}

/// Keeps the screen on while anything holds it: the workout screen holds
/// it while it is mounted and Settings' "Keep screen awake" is on (H22).
/// Holders, not a switch, so a workout screen opening while the last one is
/// still closing (minimise, then Resume at once) doesn't let the screen
/// sleep. The phone hears of a change only.
class KeepScreenAwake {
  KeepScreenAwake(this._screen);

  final ScreenAwake _screen;
  final Set<Object> _holders = {};
  bool _on = false;

  /// Whether the screen is being kept on.
  bool get isOn => _on;

  void hold(Object holder) {
    _holders.add(holder);
    _apply();
  }

  void release(Object holder) {
    _holders.remove(holder);
    _apply();
  }

  void _apply() {
    final on = _holders.isNotEmpty;
    if (on == _on) return;
    _on = on;
    _screen.setOn(on);
  }
}
