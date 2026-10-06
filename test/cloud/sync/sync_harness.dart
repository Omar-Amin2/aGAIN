import 'package:flutter/foundation.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/memory_sync_store.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';

/// Shared test clock: devices and the fake server read it (each device may
/// add its own skew).
class TestClock {
  TestClock([DateTime? start]) : _now = start ?? DateTime.utc(2026, 10, 6, 9);

  DateTime _now;
  DateTime now() => _now;
  int get ms => _now.millisecondsSinceEpoch;
  void advance(Duration d) => _now = _now.add(d);
}

const uid = 'alice';

final consent = CloudConsent(version: CloudConsent.currentVersion, cloudAt: DateTime.utc(2026, 10, 1));
final bodyConsent = CloudConsent(
  version: CloudConsent.currentVersion,
  cloudAt: DateTime.utc(2026, 10, 1),
  bodyDataAt: DateTime.utc(2026, 10, 1),
);

/// The bundled library both devices ship with.
const library = <String, Map<String, Object?>>{
  'seed-bench': {'name': 'Bench Press', 'muscleGroup': 'Chest', 'equipmentType': 'Barbell'},
  'seed-squat': {'name': 'Back Squat', 'muscleGroup': 'Legs', 'equipmentType': 'Barbell'},
  'seed-row': {'name': 'Barbell Row', 'muscleGroup': 'Back', 'equipmentType': 'Barbell'},
};

/// A shared fake Firestore on the test clock.
FakeSyncRemote fakeRemote(TestClock clock) => FakeSyncRemote(clockMicros: () => clock.now().microsecondsSinceEpoch);

/// One phone: a database, an engine and the app actions a user takes.
class Device {
  Device(
    this.name, {
    required this.remote,
    required this.clock,
    this.skew = Duration.zero,
    String? installId,
    SyncLimits limits = const SyncLimits(),
    MemorySyncStore? store,
    InstallIdStore? installIds,
  }) : installIds = installIds ?? MemoryInstallIdStore(installId ?? 'install-$name') {
    this.store = store ?? MemorySyncStore(clock: now);
    engine = SyncEngine(
      store: this.store,
      remote: remote,
      installIds: this.installIds,
      clock: now,
      limits: limits,
      appVersion: '1.0.0',
      yieldToUi: () async {},
    );
  }

  final String name;
  final FakeSyncRemote remote;
  final TestClock clock;
  Duration skew;
  final InstallIdStore installIds;
  late final MemorySyncStore store;
  late final SyncEngine engine;
  var account = SyncAccount(uid: uid, consent: consent);
  var _ids = 0;

  DateTime now() => clock.now().add(skew);

  String newId(String kind) => '$name-$kind-${++_ids}';

  Future<void> install() => store.seedLibrary(library);

  Future<AttachResult> signIn({AttachMode mode = AttachMode.merge, String as = uid}) {
    account = SyncAccount(uid: as, consent: account.consent);
    return engine.attach(as, mode: mode);
  }

  Future<SyncReport> sync({
    SyncDirection direction = SyncDirection.both,
    bool ignoreBackoff = true,
    void Function(SyncProgress)? onProgress,
  }) => engine.syncOnce(account: account, direction: direction, ignoreBackoff: ignoreBackoff, onProgress: onProgress);

  Future<SyncReport> push() => sync(direction: SyncDirection.pushOnly);
  Future<SyncReport> pull() => sync(direction: SyncDirection.pullOnly);

  // ---- app actions ----

  /// A [legacy] session has no writer, like every session from before v7
  /// (and anything a seeder writes).
  Future<String> startSession({String? id, String? routineId, bool legacy = false}) async {
    final sid = id ?? newId('session');
    await store.put(SyncEntity.session, sid, {
      'date': now().millisecondsSinceEpoch,
      'durationSeconds': 0,
      'routineId': routineId,
      'finishedAt': null,
      'writerDeviceId': legacy ? null : (await installIds.read()) ?? 'install-$name',
    });
    return sid;
  }

  /// The app's `pruneEmptySessions` on the next launch: this phone's
  /// sessions with no sets (money.md §3.4, `SyncSchema.isWrittenHere`).
  /// Returns the pruned ids.
  Future<List<String>> pruneEmptySessions() async {
    final deviceId = store.state.deviceId ?? (await installIds.read()) ?? 'install-$name';
    final pruned = <String>[];
    for (final MapEntry(key: id, value: s) in sessions.entries.toList()) {
      final hasSets = sets.values.any((e) => e.fields['sessionId'] == id);
      if (!hasSets && SyncSchema.isWrittenHere(s.fields[SyncSchema.writerField], deviceId)) {
        await store.remove(SyncEntity.session, id);
        pruned.add(id);
      }
    }
    return pruned;
  }

  Future<String> logSet(
    String sessionId, {
    String? id,
    String exerciseId = 'seed-bench',
    int reps = 5,
    double weightKg = 100,
    int setNumber = 1,
  }) async {
    final setId = id ?? newId('set');
    await store.put(SyncEntity.set, setId, {
      'sessionId': sessionId,
      'exerciseId': exerciseId,
      'reps': reps,
      'weightKg': weightKg,
      'rpe': null,
      'setNumber': setNumber,
      'loggedAt': now().millisecondsSinceEpoch,
    });
    return setId;
  }

  Future<void> editSet(String id, {int? reps, double? weightKg}) =>
      store.put(SyncEntity.set, id, {'reps': ?reps, 'weightKg': ?weightKg});

  Future<void> finishSession(String id, {int seconds = 1800}) => store.put(SyncEntity.session, id, {
    'durationSeconds': seconds,
    'finishedAt': now().millisecondsSinceEpoch,
  });

  Future<String> saveRoutine(String name, List<String> exerciseIds, {String? id}) async {
    final rid = id ?? newId('routine');
    final existing = store.record(SyncEntity.routine, rid);
    final oldItems = (existing?.fields['items'] as List?)?.cast<Map<Object?, Object?>>() ?? const [];
    await store.put(SyncEntity.routine, rid, {
      'name': name,
      'createdAt': existing?.fields['createdAt'] ?? now().millisecondsSinceEpoch,
      'items': [
        for (final (i, ex) in exerciseIds.indexed)
          {
            // Items keep their ids across saves (roadmap P1).
            'id': i < oldItems.length ? oldItems[i]['id'] : newId('item'),
            'exerciseId': ex,
            'targetSets': 3,
            'targetReps': 8,
            'targetWeightKg': 60.0,
            'order': i,
            'restSeconds': 90,
          },
      ],
    });
    return rid;
  }

  Map<String, LocalRecord> get sets => store.records(SyncEntity.set);
  Map<String, LocalRecord> get sessions => store.records(SyncEntity.session);
}

/// Syncs every device, round after round, until a whole round moves
/// nothing, so changes have travelled all the way around.
/// Fails if that takes more than [maxRounds].
Future<void> settle(List<Device> devices, {int maxRounds = 25}) async {
  for (var round = 0; round < maxRounds; round++) {
    var quiet = true;
    for (final d in devices) {
      d.remote.offline = false;
      final r = await d.sync();
      if (const bool.fromEnvironment('SYNC_TRACE')) debugPrint('round $round ${d.name}: $r');
      // Pending entries may be workouts held back until they have a set;
      // the caller prunes those. Anything moving, refused or failing is not
      // quiet.
      if (r.pushed > 0 || r.pulled > 0 || r.rejected > 0 || r.parked > 0 || !r.ok) quiet = false;
    }
    if (quiet) return;
  }
  throw StateError('devices did not settle in $maxRounds rounds');
}

/// The account's cloud copy in the shape of `MemorySyncStore.snapshot`.
Map<String, Object?> remoteSnapshot(FakeSyncRemote remote, {String user = uid}) {
  final out = <String, Object?>{};
  final tombstones = <String>{};
  for (final spec in SyncSchema.entities) {
    final rows = <String, Object?>{};
    for (final MapEntry(key: id, value: data) in remote.docs(user, spec.collection).entries) {
      if (SyncSchema.forDoc(spec.collection, id)?.entity != spec.entity) continue;
      if (data['deleted'] == true) {
        tombstones.add(SyncKey(spec.entity, id).toString());
      } else {
        rows[id] = SyncCodec.storable(spec, SyncCodec.fromRemote(spec, data));
      }
    }
    out[spec.entity.key] = rows;
  }
  out['tombstones'] = tombstones;
  return out;
}
