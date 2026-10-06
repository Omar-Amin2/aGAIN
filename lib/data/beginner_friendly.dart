/// The library's "Beginner-friendly" exercises (roadmap §4.9): the chip
/// a Beginner's library starts on while browsing, and what ranks first when
/// they search.
library;

import '../db/seed_data.dart';
import '../models/exercise.dart';
import 'starter_programs.dart';

abstract final class BeginnerFriendly {
  /// Every exercise a starter program uses (`starter_programs.dart`).
  static final Set<String> starterIds = {
    for (final t in StarterPrograms.all) ...t.exerciseIds,
  };

  /// The ids in P5b's swap groups (`lib/data/swap_groups.dart`, "Switch
  /// exercise"). Empty until that table exists; P5b adds its ids here.
  static const Set<String> swapIds = {};

  /// The ten exercises every install starts with (`seedExercises`).
  static final Set<String> seedIds = {for (final e in seedExercises) e.id};

  /// The free-exercise-db rule: a beginner-level strength exercise. Custom
  /// exercises have no level, so they aren't.
  static bool byData(Exercise e) => e.level == 'beginner' && e.category == 'strength';

  /// The beginner-friendly ids of [library]: [starterIds], [swapIds] and
  /// [seedIds], plus every exercise [byData] picks. Only ids [library] has.
  static Set<String> idsIn(Iterable<Exercise> library) {
    final curated = {...starterIds, ...swapIds, ...seedIds};
    return {
      for (final e in library)
        if (curated.contains(e.id) || byData(e)) e.id,
    };
  }
}
