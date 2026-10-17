import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/workout_session.dart';
import '../l10n/l10n.dart';

/// A finished workout as Apple Health (or, later, Health Connect) keeps it:
/// a strength-training session from [start] to [end].
@immutable
class HealthWorkout {
  const HealthWorkout({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.sets = 0,
    this.volumeKg = 0,
  });

  /// The workout's own id: what [HealthExport] remembers, so a workout goes
  /// to Health once.
  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final int sets;
  final double volumeKg;

  /// Health refuses a workout that ends as it starts.
  static const minSeconds = 60;

  /// Finished workout [s] as Health keeps it: from its start for the length
  /// History shows, its active time, never the wall clock to when Finish
  /// was tapped. Pauses and long time away aren't workout time (roadmap P3
  /// item 6), so a workout finished the next morning isn't 14 hours there
  /// (owner, over p8d's "start to finish"). A past workout's is the length
  /// the lifter gave it, as its stored finish is. At least [minSeconds].
  factory HealthWorkout.of(WorkoutSession s, {required String title, int sets = 0, double volumeKg = 0}) {
    final seconds = s.durationSeconds < minSeconds ? minSeconds : s.durationSeconds;
    return HealthWorkout(
      id: s.id,
      title: title,
      start: s.date,
      end: s.date.add(Duration(seconds: seconds)),
      sets: sets,
      volumeKg: volumeKg,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'sets': sets,
        'volumeKg': volumeKg,
      };
}

/// Where finished workouts can be saved for the phone's health app (roadmap
/// P8: Apple Health and Health Connect, opt-in). The app works the same
/// without one.
abstract class HealthExporter {
  /// "Apple Health" or "Health Connect", for Settings' row.
  String get name;

  /// Whether this phone has the health store and the build can write to it.
  Future<bool> isAvailable();

  /// Asks the lifter to let the app save workouts (the system's own sheet,
  /// once); true when it may.
  Future<bool> requestAccess();

  /// Saves [workout]; false when it couldn't (no access, the store said no).
  Future<bool> save(HealthWorkout workout);

  /// Takes the app's own copy of workout [id] out of the store (F272): the
  /// lifter deleted it in the app. Returns how many it took out, 0 when
  /// there was none (which is harmless) or it couldn't. Needs only the
  /// access [save] does.
  Future<int> remove(String id);

  /// Saves [workout] in place of any copy the store has of it: one put
  /// back after [remove]. False when it couldn't.
  Future<bool> replace(HealthWorkout workout);
}

/// None on this platform or build: Settings shows no row.
class NoHealthExporter implements HealthExporter {
  const NoHealthExporter();

  @override
  String get name => tr('Health');

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<bool> save(HealthWorkout workout) async => false;

  @override
  Future<int> remove(String id) async => 0;

  @override
  Future<bool> replace(HealthWorkout workout) async => false;
}

/// Apple Health through HealthKit (`ios/Runner/AppDelegate.swift`'s
/// `HealthChannel`): writes an `HKWorkout` of traditional strength training.
/// Health Connect on Android is a manual step (`docs/plan/manual-steps.md`,
/// p8d): until it is added, Android gets [NoHealthExporter].
class ChannelHealthExporter implements HealthExporter {
  const ChannelHealthExporter([this._channel = const MethodChannel('workout_tracker/health')]);

  final MethodChannel _channel;

  @override
  String get name => tr('Apple Health');

  @override
  Future<bool> isAvailable() => _call('isAvailable');

  @override
  Future<bool> requestAccess() => _call('requestAccess');

  @override
  Future<bool> save(HealthWorkout workout) => _call('saveWorkout', workout.toMap());

  /// HealthKit's `deleteObjects` on the workouts with [id] as their
  /// `HKMetadataKeyExternalUUID`: only the app's own.
  @override
  Future<int> remove(String id) async {
    try {
      return await _channel.invokeMethod<int>('deleteWorkout', {'id': id}) ?? 0;
    } on PlatformException catch (e) {
      debugPrint('Health deleteWorkout: ${e.message}');
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  /// HealthKit keeps no id of its own to save over: the old copy goes, then
  /// the new one is saved.
  @override
  Future<bool> replace(HealthWorkout workout) async {
    await remove(workout.id);
    return save(workout);
  }

  Future<bool> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException catch (e) {
      debugPrint('Health $method: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Records instead of saving (tests).
class FakeHealthExporter implements HealthExporter {
  FakeHealthExporter({this.available = true, this.grants = true});

  bool available;
  bool grants;
  final saved = <HealthWorkout>[];
  int accessRequests = 0;

  /// The ids [remove] was asked to take out, in order.
  final removed = <String>[];

  @override
  String get name => tr('Apple Health');

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> requestAccess() async {
    accessRequests++;
    return grants;
  }

  @override
  Future<bool> save(HealthWorkout workout) async {
    if (!available || !grants) return false;
    saved.add(workout);
    return true;
  }

  /// Takes [id]'s copies out of [saved], as Health would.
  @override
  Future<int> remove(String id) async {
    removed.add(id);
    if (!available || !grants) return 0;
    final before = saved.length;
    saved.removeWhere((w) => w.id == id);
    return before - saved.length;
  }

  @override
  Future<bool> replace(HealthWorkout workout) async {
    await remove(workout.id);
    return save(workout);
  }
}

/// The lifter's opt-in and the workouts already sent (roadmap P8): each
/// finished workout goes to the health app once, and only while the
/// switch is on.
class HealthExport {
  HealthExport(this._prefs, this.exporter);

  final SharedPreferences _prefs;
  final HealthExporter exporter;

  static const enabledKey = 'health.export';
  static const sentKey = 'health.sent';

  /// Workouts [remove] took out of the health app (F272): the only ones
  /// [restore] puts back, so a workout never sent (the switch off then, or
  /// before it was turned on) isn't sent by a restore.
  static const withdrawnKey = 'health.withdrawn';

  /// How many sent ids are kept: enough that a workout finished again (a
  /// past one, or after a crash) isn't sent twice.
  static const keep = 200;

  bool get enabled => _prefs.getBool(enabledKey) ?? false;

  /// Turns it on (asking for access first; off again when refused) or off.
  /// Returns whether it is on.
  Future<bool> setEnabled(bool on) async {
    if (on && !await exporter.requestAccess()) {
      await _prefs.setBool(enabledKey, false);
      return false;
    }
    await _prefs.setBool(enabledKey, on);
    return on;
  }

  /// Sends [workout] when the switch is on and it wasn't sent before.
  /// Returns whether it was sent now. Never throws: Health is a copy.
  Future<bool> send(HealthWorkout workout) async {
    if (!enabled) return false;
    final sent = _prefs.getStringList(sentKey) ?? const [];
    if (sent.contains(workout.id)) return false;
    try {
      if (!await exporter.save(workout)) return false;
    } catch (e) {
      debugPrint('Health export of ${workout.id}: $e');
      return false;
    }
    final next = [...sent, workout.id];
    await _prefs.setStringList(sentKey, next.length > keep ? next.sublist(next.length - keep) : next);
    return true;
  }

  /// Each workout's removals and restores, one at a time: a delete and its
  /// Undo straight after would race, and a delete still on its way could
  /// take out the copy just put back.
  final _queue = <String, Future<void>>{};

  Future<bool> _serial(String id, Future<bool> Function() run) {
    final next = (_queue[id] ?? Future<void>.value()).then((_) => run());
    final done = next.then<void>((_) {}, onError: (Object _) {});
    _queue[id] = done;
    done.whenComplete(() {
      if (identical(_queue[id], done)) _queue.remove(id);
    });
    return next;
  }

  /// Takes workout [id]'s copy out of the health app (F272): the lifter
  /// deleted it here. Whenever it may be there: with the switch turned off
  /// since too (their own copy of a workout they deleted), and not only for
  /// [sentKey]'s ids, which keep the last [keep]. One taken out is noted
  /// ([withdrawnKey]) for [restore]. Returns whether one was. Never throws.
  Future<bool> remove(String id) => _serial(id, () async {
        try {
          if (await exporter.remove(id) <= 0) return false;
        } catch (e) {
          debugPrint('Health removal of $id: $e');
          return false;
        }
        final withdrawn = [...?_prefs.getStringList(withdrawnKey)]..remove(id);
        final next = [...withdrawn, id];
        await _prefs.setStringList(withdrawnKey, next.length > keep ? next.sublist(next.length - keep) : next);
        return true;
      });

  /// Puts [workout] back in the health app: its delete undone, or restored
  /// from Recently deleted. Only when [remove] took it out, and while the
  /// switch is on. Returns whether it was. Never throws.
  Future<bool> restore(HealthWorkout workout) => _serial(workout.id, () async {
        final withdrawn = _prefs.getStringList(withdrawnKey) ?? const [];
        if (!enabled || !withdrawn.contains(workout.id)) return false;
        try {
          if (!await exporter.replace(workout)) return false;
        } catch (e) {
          debugPrint('Health restore of ${workout.id}: $e');
          return false;
        }
        await _prefs.setStringList(withdrawnKey, [...withdrawn]..remove(workout.id));
        return true;
      });
}
