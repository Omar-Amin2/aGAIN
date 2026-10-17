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

  /// Moves the copy of [workout] (by its id) saved before to its start and
  /// end now (F273); false when there is none, or it couldn't.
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

  @override
  Future<bool> replace(HealthWorkout workout) => _call('replaceWorkout', workout.toMap());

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
  final replaced = <HealthWorkout>[];
  int accessRequests = 0;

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

  @override
  Future<bool> replace(HealthWorkout workout) async {
    if (!available || !grants || !saved.any((w) => w.id == workout.id)) return false;
    replaced.add(workout);
    return true;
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

  /// Moves a workout's copy to where [workout] is now (F273): History's
  /// Change date, for a late finish or a backfill on the wrong day, is the
  /// lifter's way to fix exactly the workouts whose copy is on the wrong
  /// day. While the switch is on; a workout never sent (or sent before the
  /// [keep] last) has no copy, which the store itself answers, so [sentKey]
  /// isn't asked. One move of a workout at a time: two quick ones would
  /// race. Returns whether it moved. Never throws.
  Future<bool> replace(HealthWorkout workout) {
    if (!enabled) return Future.value(false);
    final id = workout.id;
    final run = (_moving[id] ?? Future.value(false)).then((_) async {
      try {
        return await exporter.replace(workout);
      } catch (e) {
        debugPrint('Health move of $id: $e');
        return false;
      }
    });
    _moving[id] = run;
    return run.whenComplete(() {
      if (identical(_moving[id], run)) _moving.remove(id);
    });
  }

  /// The move under way of each workout, in [replace].
  final _moving = <String, Future<bool>>{};
}
