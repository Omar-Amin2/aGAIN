import 'package:clock/clock.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../models/body_measurement.dart';
import '../../models/user_profile.dart';
import 'body_measurement_repository.dart';

class ProfileRepository {
  ProfileRepository(this._db);
  final Database _db;

  static const table = 'user_profile';

  /// How far a saved body weight must move to count as a new weigh-in:
  /// half the 0.1 shown in Settings, so saving a weight shown rounded (or
  /// converted from lb and back) logs nothing.
  static const weightChangeKg = 0.05;

  Future<UserProfile> get() async {
    final rows = await _db.query(table, limit: 1);
    return rows.isEmpty ? const UserProfile() : UserProfile.fromMap(rows.first);
  }

  /// Saves the profile. A body weight that changed (or is set for the first
  /// time) is also logged as a weight measurement dated now: Settings'
  /// field is the only place to enter one until the Measures screen
  /// replaces it (logging.md §16.3), and the body-weight timeline prefers
  /// measurements to the profile (§16.1), so without it an edit here would
  /// lose to the weight copied at the v6 upgrade. A weight the
  /// measurements table refuses (1000 kg or more) is saved on the profile
  /// only.
  ///
  /// Single-row table: nothing references it, so REPLACE is safe here.
  Future<void> save(UserProfile profile) => _db.transaction((txn) async {
        final before = await txn.query(table, columns: ['weight_kg'], limit: 1);
        final old = before.isEmpty ? null : (before.single['weight_kg'] as num?)?.toDouble();
        await txn.insert(table, profile.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
        final kg = profile.weightKg;
        if (kg == null || !MeasurementKind.weight.accepts(kg)) return;
        if (old != null && (kg - old).abs() <= weightChangeKg) return;
        await BodyMeasurementRepository(txn).insert(BodyMeasurement(
          id: const Uuid().v4(),
          kind: MeasurementKind.weight,
          value: kg,
          measuredAt: clock.now(),
        ));
      });
}
