import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/body_measurement_repository.dart';
import '../models/body_measurement.dart';
import '../models/bodyweight_timeline.dart';
import '../models/inbody_scan.dart';
import '../utils/date_grouping.dart';

/// The lifter's body measurements (logging.md §16.1): weigh-ins, body fat
/// and tape measurements, for the Measures screen, Settings' body weight,
/// Trends' Body card, the progress photo compare and bodyweight volume
/// ([weightTimeline]).
///
/// [load] reads every measurement: a few a week at most, so years of them
/// are a few thousand rows. A write goes to the database first and is then
/// read back, so the list keeps the repository's order (newest first, the
/// later saved first on a tie). [delete] is the exception: the row leaves
/// the list at once, as a swiped row leaves the screen, and comes back if
/// the write fails. Every measurement kind is free (the free promise).
class BodyStore extends ChangeNotifier {
  BodyStore(this._repo);

  final BodyMeasurementRepository _repo;

  List<BodyMeasurement> _all = const [];
  double? _profileWeightKg;
  BodyweightTimeline? _timeline;
  List<InBodyScan>? _scans;
  bool _loaded = false;

  /// Whether [load] has finished once.
  bool get isLoaded => _loaded;

  /// Every measurement, newest first.
  List<BodyMeasurement> get measurements => _all;

  bool get isEmpty => _all.isEmpty;

  /// Reads everything again: at launch, and after an erase or a restore.
  Future<void> load() async {
    final all = await _repo.list();
    final profile = await _repo.profileWeightKg();
    _set(all, profile);
  }

  void _set(List<BodyMeasurement> all, double? profileWeightKg) {
    _all = List.unmodifiable(all);
    _profileWeightKg = profileWeightKg;
    _timeline = null;
    _scans = null;
    _loaded = true;
    notifyListeners();
  }

  /// The measurements of [kind], newest first.
  List<BodyMeasurement> history(MeasurementKind kind) =>
      [for (final m in _all) if (m.kind == kind) m];

  /// The newest measurement of [kind]; null when there is none.
  BodyMeasurement? latest(MeasurementKind kind) {
    for (final m in _all) {
      if (m.kind == kind) return m;
    }
    return null;
  }

  /// The newest measurement of each kind that has one.
  Map<MeasurementKind, BodyMeasurement> get latestPerKind {
    final latest = <MeasurementKind, BodyMeasurement>{};
    for (final m in _all) {
      latest.putIfAbsent(m.kind, () => m);
    }
    return latest;
  }

  /// The measurement [id]; null when there is none.
  BodyMeasurement? find(String id) {
    for (final m in _all) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// The body weight on any day (logging.md §16.1, §17.1): the latest
  /// weigh-in on or before it, else the earliest after it, else the old
  /// profile weight, else none. Bodyweight volume reads
  /// `weightTimeline.at(session.date)`.
  BodyweightTimeline get weightTimeline => _timeline ??= BodyweightTimeline(
        // Oldest first, ties in the order saved, as the timeline reads them.
        _all.reversed,
        profileWeightKg: _profileWeightKg,
      );

  /// The body weight now, in kg ([weightTimeline] today); null when there
  /// is neither a weigh-in nor a profile weight.
  double? get currentWeightKg => weightTimeline.at(clock.now());

  /// The weigh-in nearest to [at], before or after it (a progress photo's
  /// weight: the compare shows it with its date); null without one. Of two
  /// as near, the earlier.
  BodyMeasurement? nearestWeighIn(DateTime at) {
    BodyMeasurement? best;
    Duration? gap;
    for (final m in _all) {
      if (m.kind != MeasurementKind.weight) continue;
      final d = m.measuredAt.difference(at).abs();
      if (gap == null || d < gap || (d == gap && m.measuredAt.isBefore(best!.measuredAt))) {
        best = m;
        gap = d;
      }
    }
    return best;
  }

  /// How [kind] moved over the [window] before [now] (logging.md §16.2's
  /// "change over 30 days"): Measures' and Trends' body weight cards.
  /// Null without an entry of it.
  RecentChange? recentChange(MeasurementKind kind,
          {required DateTime now, Duration window = RecentChange.defaultWindow}) =>
      RecentChange.of(history(kind), now: now, window: window);

  /// Saves a new measurement of [value] (stored units: kg, % or cm) and
  /// returns it. Throws an [ArgumentError] for a value the table refuses,
  /// with nothing written.
  Future<BodyMeasurement> add({
    required MeasurementKind kind,
    required double value,
    required DateTime measuredAt,
    String? note,
  }) async {
    final m = BodyMeasurement(
      id: const Uuid().v4(),
      kind: kind,
      value: value,
      measuredAt: measuredAt,
      note: _clean(note),
    );
    await _repo.insert(m);
    await load();
    return m;
  }

  /// Saves a corrected measurement (its kind, value, day or note). Throws as
  /// [add] does.
  Future<void> update(BodyMeasurement m) async {
    await _repo.update(m.copyWith(note: () => _clean(m.note)));
    await load();
  }

  /// The InBody scans, newest first (decisions, 18 Oct).
  List<InBodyScan> get scans => _scans ??= List.unmodifiable(InBodyScan.group(_all));

  /// The scan [id]; null when there is none.
  InBodyScan? scan(String id) {
    for (final s in scans) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Saves an InBody scan of [values] (stored units, one per kind) taken at
  /// [measuredAt], all of them or none, and returns it. [editing] is the
  /// scan corrected: its rows keep their ids, and a kind left out of
  /// [values] is deleted. Throws an [ArgumentError] for a value the table
  /// refuses, or when [values] is empty, with nothing written.
  Future<InBodyScan> saveScan({
    required Map<MeasurementKind, double> values,
    required DateTime measuredAt,
    String? note,
    InBodyScan? editing,
  }) async {
    if (values.isEmpty) throw ArgumentError.value(values, 'values', 'a scan needs a value');
    final id = editing?.id ?? const Uuid().v4();
    final rows = [
      for (final MapEntry(key: kind, :value) in values.entries)
        BodyMeasurement(
          id: editing?.values[kind]?.id ?? const Uuid().v4(),
          kind: kind,
          value: value,
          measuredAt: measuredAt,
          note: _clean(note),
          scanId: id,
        ),
    ];
    await _repo.saveScan(rows, replacing: editing?.id);
    await load();
    return scan(id)!;
  }

  /// Deletes the scan [id]'s values. Its sheet photo is the caller's
  /// (`InBodySheetPhotos`).
  Future<void> deleteScan(String id) async {
    await _repo.deleteScan(id);
    await load();
  }

  /// Deletes [id] and returns what was deleted, for Undo ([restore]); null
  /// when there was none. It leaves [measurements] at once; if the write
  /// fails it comes back and the error is rethrown.
  Future<BodyMeasurement?> delete(String id) async {
    final gone = find(id);
    if (gone == null) return null;
    final before = _all;
    _all = List.unmodifiable([for (final m in _all) if (m.id != id) m]);
    _timeline = null;
    _scans = null;
    notifyListeners();
    try {
      await _repo.delete(id);
    } catch (_) {
      _all = before;
      _timeline = null;
      _scans = null;
      notifyListeners();
      rethrow;
    }
    return gone;
  }

  /// Puts back a measurement [delete] returned (Undo), with its id, so a
  /// progress photo linked to it is linked again. Nothing happens when it
  /// is already there (a second Undo). Signed in, the Undo wins over its
  /// own delete ([forgetDelete]); one already in the account comes back
  /// under a new id. Returns it as written.
  Future<BodyMeasurement> restore(BodyMeasurement m) async {
    if (await _repo.find(m.id) != null) return m;
    final asWas = await forgetDelete?.call(m) ?? true;
    final back = asWas
        ? m
        : BodyMeasurement(
            id: const Uuid().v4(), kind: m.kind, value: m.value, measuredAt: m.measuredAt, note: m.note, scanId: m.scanId);
    await _repo.insert(back);
    await load();
    return back;
  }

  /// Set by sync (`SyncController`): before [restore] puts a measurement
  /// back, forgets its delete if it never left this phone, which the next
  /// push would otherwise send, taking it away again. False when it reached
  /// the account already (`SyncEngine.forgetUnsentDeletes`).
  Future<bool> Function(BodyMeasurement m)? forgetDelete;

  static String? _clean(String? note) {
    final t = note?.trim();
    return t == null || t.isEmpty ? null : t;
  }
}

/// One kind's latest entry against the one nearest the start of a window
/// before it ([BodyStore.recentChange]): "−0.8 kg in 30 days" when that
/// entry is about the window's age, else since its real day, so a change
/// over a year never reads as one over a month.
class RecentChange {
  const RecentChange._(
      {required this.latest, required this.before, required this.since, required this.window, required this.isFirst});

  /// Logging.md §16.2's 30 days.
  static const defaultWindow = Duration(days: 30);

  /// [newestFirst] is one kind's history, newest first; null when empty.
  static RecentChange? of(List<BodyMeasurement> newestFirst,
      {required DateTime now, Duration window = defaultWindow}) {
    if (newestFirst.isEmpty) return null;
    final latest = newestFirst.first;
    final since = now.subtract(window);
    BodyMeasurement? before;
    // Nothing logged in the window: nothing to compare in it.
    if (!latest.measuredAt.isBefore(since)) {
      Duration? gap;
      for (final m in newestFirst.skip(1)) {
        final d = m.measuredAt.difference(since).abs();
        if (gap == null || d < gap || (d == gap && m.measuredAt.isBefore(before!.measuredAt))) {
          before = m;
          gap = d;
        }
      }
    }
    return RecentChange._(
        latest: latest, before: before, since: since, window: window, isFirst: newestFirst.length == 1);
  }

  /// The newest entry.
  final BodyMeasurement latest;

  /// The entry [latest] is compared with: the one nearest [since], either
  /// side; null when there is only one, or [isStale].
  final BodyMeasurement? before;

  /// The window's start.
  final DateTime since;
  final Duration window;

  /// Only one entry of the kind, however old.
  final bool isFirst;

  /// More than one entry, the latest older than the window.
  bool get isStale => !isFirst && latest.measuredAt.isBefore(since);

  /// [latest] − [before], in stored units; null without [before].
  double? get delta => before == null ? null : latest.value - before!.value;

  /// [before] is within a calendar day of the window's start: the change
  /// reads as one over the window.
  bool get spansWindow => before != null && calendarDaysBetween(before!.measuredAt, since).abs() <= 1;
}
