import 'exercise.dart';
import '../l10n/l10n.dart';

/// The 17 muscles of free-exercise-db, as `exercises.primary_muscles` and
/// `secondary_muscles` store them (schema v6): what the muscle map draws and
/// hard sets per muscle count (logging.md §19).
enum Muscle {
  abdominals('abdominals', 'Abs'),
  abductors('abductors', 'Abductors'),
  adductors('adductors', 'Adductors'),
  biceps('biceps', 'Biceps'),
  calves('calves', 'Calves'),
  chest('chest', 'Chest'),
  forearms('forearms', 'Forearms'),
  glutes('glutes', 'Glutes'),
  hamstrings('hamstrings', 'Hamstrings'),
  lats('lats', 'Lats'),
  lowerBack('lower back', 'Lower back'),
  middleBack('middle back', 'Middle back'),
  neck('neck', 'Neck'),
  quadriceps('quadriceps', 'Quads'),
  shoulders('shoulders', 'Shoulders'),
  traps('traps', 'Traps'),
  triceps('triceps', 'Triceps');

  const Muscle(this.dbName, this._label);

  /// The dataset's name, as stored.
  final String dbName;

  /// The name the app shows.
  final String _label;

  String get label => trMuscle(_label);

  /// [label] in English whatever the language: the catalog's key, and what
  /// the library's search index holds (built once, not per language).
  String get englishLabel => _label;

  /// The muscle stored as [name]; null for anything else (a newer
  /// dataset's name, a typo in a shared file).
  static Muscle? fromName(String name) {
    final n = name.trim().toLowerCase();
    for (final m in values) {
      if (m.dbName == n) return m;
    }
    return null;
  }

  /// The muscles in [names] this build knows, each once, in their order.
  static List<Muscle> parse(Iterable<String> names) {
    final out = <Muscle>[];
    for (final n in names) {
      final m = fromName(n);
      if (m != null && !out.contains(m)) out.add(m);
    }
    return out;
  }

  /// The bucket hard sets are counted in (§19.2).
  MuscleBucket get bucket => switch (this) {
        chest => MuscleBucket.chest,
        lats || middleBack => MuscleBucket.back,
        lowerBack => MuscleBucket.lowerBack,
        traps || neck => MuscleBucket.trapsNeck,
        shoulders => MuscleBucket.shoulders,
        biceps => MuscleBucket.biceps,
        triceps => MuscleBucket.triceps,
        forearms => MuscleBucket.forearms,
        quadriceps => MuscleBucket.quads,
        hamstrings => MuscleBucket.hamstrings,
        glutes => MuscleBucket.glutes,
        adductors || abductors => MuscleBucket.hips,
        calves => MuscleBucket.calves,
        abdominals => MuscleBucket.abs,
      };
}

/// Where weekly hard sets are counted (logging.md §19.2): free-exercise-db's
/// 17 muscles in 14 groups, then the coarse groups of exercises without
/// muscle data (custom exercises from before v6, imported ones), which fall
/// back on their muscle group.
enum MuscleBucket {
  chest('Chest'),
  back('Back'),
  lowerBack('Lower back'),
  trapsNeck('Traps and neck'),
  shoulders('Shoulders'),
  biceps('Biceps'),
  triceps('Triceps'),
  forearms('Forearms'),
  quads('Quads'),
  hamstrings('Hamstrings'),
  glutes('Glutes'),
  hips('Hips'),
  calves('Calves'),
  abs('Abs'),

  /// A Legs exercise with no muscles listed.
  legsUnspecified('Legs (unspecified)'),

  /// An Arms exercise with no muscles listed.
  armsUnspecified('Arms (unspecified)'),

  /// A muscle group the app doesn't file (an imported "Full body", a shared
  /// exercise with none).
  other('Other');

  const MuscleBucket(this._label);
  final String _label;
  String get label => trMuscle(_label);

  /// One of the 14 named from real muscles, which the map can draw; false
  /// for the coarse fallbacks.
  bool get isMuscle => index <= abs.index;

  /// The 14 buckets of real muscles, in display order.
  static final muscles = [for (final b in values) if (b.isMuscle) b];

  /// The muscles drawn for this bucket; none for the fallbacks.
  List<Muscle> get members => [for (final m in Muscle.values) if (m.bucket == this) m];

  /// The library's muscle group it is part of ([MuscleGroups]), for its
  /// plate colour (its row's pictogram on Trends); empty for [other].
  String get muscleGroup => switch (this) {
        chest => MuscleGroups.chest,
        back || lowerBack || trapsNeck => MuscleGroups.back,
        shoulders => MuscleGroups.shoulders,
        biceps || triceps || forearms || armsUnspecified => MuscleGroups.arms,
        quads || hamstrings || glutes || hips || calves || legsUnspecified => MuscleGroups.legs,
        abs => MuscleGroups.core,
        other => '',
      };

  /// Where an exercise without muscle data counts (§19.2): its muscle group.
  static MuscleBucket forGroup(String muscleGroup) => switch (muscleGroup) {
        MuscleGroups.chest => chest,
        MuscleGroups.back => back,
        MuscleGroups.shoulders => shoulders,
        MuscleGroups.core => abs,
        MuscleGroups.legs => legsUnspecified,
        MuscleGroups.arms => armsUnspecified,
        _ => other,
      };
}

/// An exercise's muscles as the app reads them: the dataset's names it
/// knows, a muscle listed as primary never again as secondary.
extension ExerciseMuscles on Exercise {
  List<Muscle> get primaryMuscleList => Muscle.parse(primaryMuscles);

  List<Muscle> get secondaryMuscleList {
    final first = primaryMuscleList;
    return [for (final m in Muscle.parse(secondaryMuscles)) if (!first.contains(m)) m];
  }

  /// Whether it has any muscle data the app can count by.
  bool get hasMuscleData => primaryMuscleList.isNotEmpty || secondaryMuscleList.isNotEmpty;
}
