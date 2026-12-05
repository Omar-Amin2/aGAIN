import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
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

  /// [toMap] read back: a workout waiting to go ([HealthExport.pendingKey]).
  factory HealthWorkout.fromMap(Map<String, Object?> m) => HealthWorkout(
        id: m['id']! as String,
        title: m['title'] as String? ?? '',
        start: DateTime.fromMillisecondsSinceEpoch((m['start']! as num).toInt()),
        end: DateTime.fromMillisecondsSinceEpoch((m['end']! as num).toInt()),
        sets: (m['sets'] as num? ?? 0).toInt(),
        volumeKg: (m['volumeKg'] as num? ?? 0).toDouble(),
      );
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

  /// Whether the app may write workouts now: false once the lifter turned
  /// access off in the Health app, which the switch alone can't show.
  Future<bool> canWrite();

  /// Saves [workout]; false when it couldn't (no access, the store said no).
  /// True as well when it is there already, so sending it again after a
  /// save that wasn't recorded here adds no second copy.
  Future<bool> save(HealthWorkout workout);

  /// Takes the app's own copy of workout [id] out of the store (F272): the
  /// lifter deleted it in the app. Returns how many it took out, 0 when
  /// there was none (which is harmless) or it couldn't. Needs only the
  /// access [save] does.
  Future<int> remove(String id);

  /// Moves the app's own copy of [workout] (by its id), saved before, to
  /// its start and end now (F273); false when there is none, or it
  /// couldn't.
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
  Future<bool> canWrite() async => false;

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
  Future<bool> canWrite() => _call('canWrite');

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

  /// HealthKit keeps no id of its own to save over: `replaceWorkout` saves
  /// the new one, with the old one's metadata, then deletes the old one.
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
  Future<bool> canWrite() async => available && grants;

  @override
  Future<bool> save(HealthWorkout workout) async {
    if (!available || !grants) return false;
    if (!saved.any((w) => w.id == workout.id)) saved.add(workout);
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

  /// [workout] in place of its copy in [saved], as Health would move it;
  /// each one moved is in [replaced] too.
  @override
  Future<bool> replace(HealthWorkout workout) async {
    final i = saved.indexWhere((w) => w.id == workout.id);
    if (!available || !grants || i < 0) return false;
    saved[i] = workout;
    replaced.add(workout);
    return true;
  }
}

/// The lifter's opt-in and the workouts already sent (roadmap P8): each
/// finished workout goes to the health app once, and only while the
/// switch is on. One that doesn't go (access turned off in the Health app,
/// the store said no, the app closed first) waits in [pendingKey] and goes
/// at the next launch or return to the app: a workout is finished once, so
/// "the next finish of that workout" (p8d) never came.
class HealthExport {
  HealthExport(this._prefs, this.exporter) {
    // Asked once, at launch: a phone doesn't gain or lose its health store
    // while the app runs, and Settings' hub and Connections read this one
    // answer, so the hub never promises a row the page doesn't have (F275).
    exporter.isAvailable().then((ok) {
      available.value = ok;
      if (ok && enabled) unawaited(refreshAccess());
    }, onError: (Object _) {});
  }

  final SharedPreferences _prefs;
  final HealthExporter exporter;

  /// Whether this phone has a health store the build can write to
  /// ([HealthExporter.isAvailable]); false until it has answered.
  final available = ValueNotifier<bool>(false);

  /// Mirrors [enabled] for listeners on Settings Hub and Connections.
  late final enabledNotifier = ValueNotifier<bool>(enabled);

  /// Last observed write-access check; null until checked.
  final accessAllowed = ValueNotifier<bool?>(null);

  /// Single cached listenable for UI observers (Settings Hub & Connections).
  late final Listenable statusListenable = Listenable.merge([available, enabledNotifier, accessAllowed]);

  static const enabledKey = 'health.export';
  static const sentKey = 'health.sent';

  /// Workouts still to go, each [HealthWorkout.toMap] as JSON: written
  /// before the save, taken off once it is in Health.
  static const pendingKey = 'health.pending';

  /// The workouts that didn't reach Health this run, by id: true when
  /// access is off, false when the store said no. The summary's quiet line.
  final unsent = ValueNotifier<Map<String, bool>>(const {});

  /// Set once the lifter's earlier workouts all went ([backfill]), so the
  /// offer doesn't come back: [sentKey] keeps only the newest [keep] ids.
  static const backfilledKey = 'health.backfilled';

  /// Workouts [remove] took out of the health app (F272), and those that
  /// were still waiting to go when they were deleted ([retry]): the only
  /// ones [restore] puts back, so a workout never sent (the switch off then,
  /// or before it was turned on) isn't sent by a restore.
  static const withdrawnKey = 'health.withdrawn';

  AppLifecycleListener? _lifecycle;
  bool _retrying = false;

  /// How many sent ids are kept: enough that a workout finished again (a
  /// past one, or after a crash) isn't sent twice.
  static const keep = 200;

  bool get enabled => _prefs.getBool(enabledKey) ?? false;

  bool get backfilled => _prefs.getBool(backfilledKey) ?? false;

  /// Whether a workout went from this phone (and so may be in Health still;
  /// turning the switch off doesn't forget them). The erase says so: F277.
  bool get hasSent => _sent.isNotEmpty;

  /// Refreshes [accessAllowed] from the underlying health store.
  Future<bool?> refreshAccess() async {
    try {
      final ok = await exporter.canWrite();
      accessAllowed.value = ok;
      return ok;
    } catch (_) {
      return null;
    }
  }

  /// Turns it on (asking for access first; off again when refused) or off.
  /// Off forgets the workouts still waiting: none goes after the lifter
  /// said stop. Returns whether it is on.
  Future<bool> setEnabled(bool on) async {
    if (on && !await exporter.requestAccess()) {
      await _prefs.setBool(enabledKey, false);
      enabledNotifier.value = false;
      return false;
    }
    await _prefs.setBool(enabledKey, on);
    enabledNotifier.value = on;
    if (on) {
      accessAllowed.value = true;
    } else {
      accessAllowed.value = null;
      await _prefs.remove(pendingKey);
      unsent.value = const {};
    }
    return on;
  }

  /// Sends [workout] when the switch is on and it wasn't sent before.
  /// Returns whether it was sent now; when it wasn't, it waits for [retry].
  /// Never throws: Health is a copy.
  Future<bool> send(HealthWorkout workout) async {
    if (!enabled || _sent.contains(workout.id)) return false;
    await later(workout);
    return _saveInTurn(workout);
  }

  /// Keeps [workout] to send at the next [retry], without trying now: a
  /// finished workout History couldn't read back yet.
  Future<void> later(HealthWorkout workout) async {
    if (!enabled || _sent.contains(workout.id)) return;
    final pending = _pending..removeWhere((w) => w.id == workout.id);
    await _setPending([...pending, workout]);
  }

  /// Sends the workouts waiting, oldest first, each as History has it now
  /// ([finished]: its finished workouts), so a date or length changed
  /// meanwhile goes as changed. One History hasn't got may be one it
  /// couldn't read back yet ([later]), so it is read by id ([read]: the
  /// database's row) and only one known to be deleted is dropped: in
  /// Recently deleted it is noted as withdrawn, for a restore to send; gone
  /// for good, it is forgotten. Without [read], or when the read fails, it
  /// waits for the next try. The first that fails stops the rest until next
  /// time.
  Future<void> retry(Iterable<WorkoutSession> finished, {Future<WorkoutSession?> Function(String id)? read}) async {
    if (!enabled || _retrying) return;
    final pending = _pending;
    if (pending.isEmpty) return;
    _retrying = true;
    try {
      final byId = {for (final s in finished) s.id: s};
      for (final w in pending) {
        if (_sent.contains(w.id)) {
          await _setPending(_pending..removeWhere((p) => p.id == w.id));
          continue;
        }
        var s = byId[w.id];
        if (s == null && read != null) {
          try {
            s = await read(w.id);
          } catch (e) {
            debugPrint('Health retry of ${w.id}: $e');
            continue;
          }
          if (s == null || s.isDeleted) {
            if (s != null) await _withdrawn(w.id);
            await _setPending(_pending..removeWhere((p) => p.id == w.id));
            continue;
          }
        }
        if (s == null || !s.isFinished) continue;
        final saved = await _saveInTurn(HealthWorkout.of(s, title: w.title, sets: w.sets, volumeKg: w.volumeKg));
        if (!saved && !_sent.contains(w.id)) break;
      }
    } finally {
      _retrying = false;
    }
  }

  /// [retry] now and each time the app comes back to the front: once the
  /// lifter allows access again in the Health app, what waited follows
  /// without another workout. [finished] gives History's finished workouts,
  /// [read] one workout from the database by id.
  void retryOnResume(Iterable<WorkoutSession> Function() finished,
      {Future<WorkoutSession?> Function(String id)? read}) {
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(retry(finished(), read: read)));
    unawaited(retry(finished(), read: read));
  }

  /// Of [finished] (History's, newest first), the workouts that never went:
  /// from before the switch, or while it was off. Imported ones are left
  /// out, since the other app may have saved them to Health already.
  List<WorkoutSession> earlier(Iterable<WorkoutSession> finished) {
    final gone = {..._sent, for (final w in _pending) w.id};
    return [for (final s in finished) if (!s.isImported && !gone.contains(s.id)) s];
  }

  /// Sends [workouts] (the [earlier] ones, when the lifter asks: F276) one
  /// at a time, [onEach] after each, and stops at the first that fails
  /// (access off, the store said no) for the lifter to try again. Returns
  /// how many went; once all did, the offer is done ([backfilled]).
  Future<int> backfill(List<HealthWorkout> workouts, {void Function(int done)? onEach}) async {
    var done = 0;
    for (final w in workouts) {
      if (!enabled || (!await _saveInTurn(w) && !_sent.contains(w.id))) break;
      onEach?.call(++done);
    }
    if (done == workouts.length) await _prefs.setBool(backfilledKey, true);
    return done;
  }

  List<String> get _sent => _prefs.getStringList(sentKey) ?? const [];

  List<HealthWorkout> get _pending {
    final out = <HealthWorkout>[];
    for (final raw in _prefs.getStringList(pendingKey) ?? const <String>[]) {
      try {
        out.add(HealthWorkout.fromMap((jsonDecode(raw) as Map).cast<String, Object?>()));
      } catch (_) {
        // Not one this version wrote: dropped with the next write.
      }
    }
    return out;
  }

  Future<void> _setPending(List<HealthWorkout> pending) => pending.isEmpty
      ? _prefs.remove(pendingKey)
      : _prefs.setStringList(pendingKey, [for (final w in pending) jsonEncode(w.toMap())]);

  /// [_save] in [workout]'s turn with its other saves, removals, restores
  /// and moves ([_serial]): the finish's send and a retry saving at once
  /// would each find no copy in the store and add one, and a delete right
  /// after the finish could run before the copy is in. False, saving
  /// nothing, once it is sent by then or the switch is off.
  Future<bool> _saveInTurn(HealthWorkout workout) => _serial(workout.id, () async {
        if (!enabled || _sent.contains(workout.id)) return false;
        return _save(workout);
      });

  /// Saves [workout]: on success marks it sent and stops it waiting; on a
  /// failure keeps why for the summary.
  Future<bool> _save(HealthWorkout workout) async {
    bool ok;
    try {
      ok = await exporter.save(workout);
    } catch (e) {
      debugPrint('Health export of ${workout.id}: $e');
      ok = false;
    }
    if (!ok) {
      final accessOff = !await exporter.canWrite().catchError((Object _) => false);
      unsent.value = {...unsent.value, workout.id: accessOff};
      return false;
    }
    await _markSent(workout.id);
    return true;
  }

  /// Workout [id] is in Health: sent, and waiting no more.
  Future<void> _markSent(String id) async {
    // Once: a workout put back ([restore]) may be in the list already.
    final next = [..._sent.where((s) => s != id), id];
    await _prefs.setStringList(sentKey, next.length > keep ? next.sublist(next.length - keep) : next);
    await _setPending(_pending..removeWhere((w) => w.id == id));
    if (unsent.value.containsKey(id)) unsent.value = {...unsent.value}..remove(id);
  }

  /// Each workout's saves ([_saveInTurn]), removals, restores and moves,
  /// one at a time: a delete and its Undo straight after would race, a
  /// delete still on its way could take out the copy just put back, and two
  /// quick moves would race.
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
        await _withdrawn(id);
        return true;
      });

  /// Notes [id] in [withdrawnKey], for [restore].
  Future<void> _withdrawn(String id) async {
    final withdrawn = [...?_prefs.getStringList(withdrawnKey)]..remove(id);
    final next = [...withdrawn, id];
    await _prefs.setStringList(withdrawnKey, next.length > keep ? next.sublist(next.length - keep) : next);
  }

  /// Puts [workout] back in the health app: its delete undone, or restored
  /// from Recently deleted. Only one in [withdrawnKey], and while the switch
  /// is on: the store has no copy of it then, so it is saved (and counted as
  /// sent). Restored with the switch off it is in Health no more: neither
  /// withdrawn nor sent from then on, so a later backfill offers it. Returns
  /// whether it was saved. Never throws.
  Future<bool> restore(HealthWorkout workout) => _serial(workout.id, () async {
        final id = workout.id;
        final withdrawn = _prefs.getStringList(withdrawnKey) ?? const [];
        if (!withdrawn.contains(id)) return false;
        final on = enabled;
        if (on) {
          try {
            if (!await exporter.save(workout)) return false;
          } catch (e) {
            debugPrint('Health restore of $id: $e');
            return false;
          }
          // One that was waiting when it was deleted is sent only now.
          await _markSent(id);
        } else {
          await _prefs.setStringList(sentKey, [..._sent]..remove(id));
        }
        await _prefs.setStringList(withdrawnKey, [...?_prefs.getStringList(withdrawnKey)]..remove(id));
        return on;
      });

  /// Moves a workout's copy to where [workout] is now (F273): History's
  /// Date and time, for a late finish or a backfill on the wrong day, is
  /// the lifter's way to fix exactly the workouts whose copy is on the
  /// wrong day. While the switch is on; a workout never sent (or sent
  /// before the [keep] last) has no copy, which the store itself answers,
  /// so [sentKey] isn't asked. Returns whether it moved. Never throws.
  Future<bool> replace(HealthWorkout workout) => _serial(workout.id, () async {
        if (!enabled) return false;
        try {
          return await exporter.replace(workout);
        } catch (e) {
          debugPrint('Health move of ${workout.id}: $e');
          return false;
        }
      });
}
