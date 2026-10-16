import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import 'known_aliases.dart';

/// How sure a match is, which decides what the review step shows.
enum MatchStatus {
  /// Imported as matched without asking (it can still be changed).
  matched,

  /// The best guess is preselected, shown in amber for the lifter to check.
  check,

  /// Nothing in the library fits: a custom exercise is created.
  create,
}

/// What a match rests on.
enum MatchReason {
  /// Our own export named the exercise's id.
  id,

  /// The lifter mapped this name before (`exercise_aliases`).
  alias,

  /// The same name, ignoring case, punctuation and plurals.
  exact,

  /// [kKnownAliases].
  known,

  /// Words in common.
  similar,

  /// Nothing fits.
  none,
}

/// A custom exercise to create for a name nothing matches, with a guessed
/// muscle group and equipment the lifter can change.
class NewExerciseSpec {
  const NewExerciseSpec({
    required this.name,
    required this.muscleGroup,
    required this.equipment,
    this.id,
    this.tracking = ExerciseTracking.weightReps,
  });

  final String name;
  final String muscleGroup;
  final String equipment;

  /// Our own export's id for it, kept so a round trip keeps the exercise.
  final String? id;

  /// How its sets are logged: what the file or the shared routine shows
  /// (a hold's times, a run's distances).
  final ExerciseTracking tracking;

  NewExerciseSpec copyWith(
          {String? name, String? muscleGroup, String? equipment, ExerciseTracking? tracking}) =>
      NewExerciseSpec(
        name: name ?? this.name,
        muscleGroup: muscleGroup ?? this.muscleGroup,
        equipment: equipment ?? this.equipment,
        id: id,
        tracking: tracking ?? this.tracking,
      );
}

/// The matcher's verdict on one name from the file.
class ExerciseMatch {
  const ExerciseMatch({
    required this.externalName,
    required this.status,
    required this.reason,
    required this.suggestion,
    this.exercise,
    this.candidates = const [],
    this.isAssisted = false,
  });

  final String externalName;
  final MatchStatus status;
  final MatchReason reason;

  /// The pick when [status] is matched or check.
  final Exercise? exercise;

  /// The closest library exercises, best first, for the review step.
  final List<Exercise> candidates;

  /// What to create if the lifter (or [status]) chooses a new exercise.
  final NewExerciseSpec suggestion;

  /// "(Assisted)": the file's weight is assistance, not load.
  final bool isAssisted;

  /// This match with [suggestion] instead (the importer adds the tracking
  /// the file's sets show).
  ExerciseMatch withSuggestion(NewExerciseSpec suggestion) => ExerciseMatch(
        externalName: externalName,
        status: status,
        reason: reason,
        suggestion: suggestion,
        exercise: exercise,
        candidates: candidates,
        isAssisted: isAssisted,
      );
}

/// Matches another app's exercise names to the library
/// (`docs/plan/design/logging.md` §11.4): our own export's id, then a saved
/// alias, the exact name, [kKnownAliases], "Name (Equipment)" read as
/// "Equipment Name", and last a score on the words in common. Pure: give it
/// the library and the saved aliases.
class ExerciseMatcher {
  /// [aliases] maps a lowercased external name to an exercise id: the
  /// file's source first, then any other source's.
  ExerciseMatcher(List<Exercise> library, {Map<String, String> aliases = const {}})
      : _aliases = aliases,
        _byId = {for (final e in library) e.id: e},
        _entries = [for (final e in library) _Entry(e)] {
    void index(Map<String, Exercise> map, String key, Exercise e) {
      // A visible exercise wins over a hidden one with the same name.
      final existing = map[key];
      if (existing == null || (existing.isArchived && !e.isArchived)) map[key] = e;
    }
    for (final entry in _entries) {
      index(_byStem, entry.stem, entry.exercise);
      index(_bySortedStem, _sortedWords(entry.exercise.name), entry.exercise);
      index(_byCompact, entry.compact, entry.exercise);
    }
    for (final MapEntry(key: name, value: id) in kKnownAliases.entries) {
      _known.putIfAbsent(stemmed(name), () => id);
    }
  }

  final Map<String, String> _aliases;
  final Map<String, Exercise> _byId;
  final List<_Entry> _entries;
  final _byStem = <String, Exercise>{};

  /// By the name's words in any order: "Incline Dumbbell Curl" is
  /// "Dumbbell Incline Curl".
  final _bySortedStem = <String, Exercise>{};

  /// By the name without spaces: "Lat Pull Down" is "Lat Pulldown".
  final _byCompact = <String, Exercise>{};
  final _known = <String, String>{};

  /// Most candidates a match lists.
  static const maxCandidates = 6;

  /// How far the best fuzzy candidate must lead the next for a match
  /// without review.
  static const clearLead = 15.0;

  ExerciseMatch match(String name,
      {String? exerciseId, String? muscleGroup, String? equipment}) {
    final split = _split(name);
    final hint = split.hint;
    final assisted = hint?.assisted ?? false;
    final ranked = _rank(split, assisted: assisted);
    final candidates = [for (final r in ranked.take(maxCandidates)) r.exercise];
    final suggestion = NewExerciseSpec(
      name: name.trim(),
      muscleGroup: _validMuscle(muscleGroup) ??
          guessMuscleGroup(split.base) ??
          (ranked.isEmpty ? MuscleGroups.chest : ranked.first.exercise.muscleGroup),
      equipment: _validEquipment(equipment) ??
          hint?.equipment ??
          (ranked.isEmpty ? 'Other' : ranked.first.exercise.equipmentType),
      id: exerciseId,
    );
    ExerciseMatch found(Exercise e, MatchReason reason, [MatchStatus status = MatchStatus.matched]) =>
        ExerciseMatch(
          externalName: name,
          status: status,
          reason: reason,
          exercise: e,
          candidates: [e, ...candidates.where((c) => c.id != e.id)].take(maxCandidates).toList(),
          suggestion: suggestion,
          isAssisted: assisted,
        );

    if (exerciseId != null && _byId[exerciseId] != null) {
      return found(_byId[exerciseId]!, MatchReason.id);
    }
    final aliased = _byId[_aliases[name.trim().toLowerCase()]];
    if (aliased != null) return found(aliased, MatchReason.alias);
    final exact = _byStem[stemmed(name)] ?? _byCompact[_words(name).join()];
    if (exact != null) return found(exact, MatchReason.exact);
    // Everything below is a guess, so an assisted name only meets assisted
    // exercises: assistance weight would read as added weight.
    if (!assisted) {
      final known = _byId[_known[stemmed(name)]];
      if (known != null) return found(known, MatchReason.known);
    }
    bool allowed(Exercise e) => !assisted || _Entry.isAssistedName(e.name);
    // The same words in another order.
    final reordered = _bySortedStem[_sortedWords(name)];
    if (reordered != null && allowed(reordered)) return found(reordered, MatchReason.exact);
    // "Bench Press (Dumbbell)" is the library's "Dumbbell Bench Press".
    if (hint != null && !hint.fromName) {
      final withEquipment = _bySortedStem[_sortedWords('${hint.word} ${split.base}')];
      if (withEquipment != null && allowed(withEquipment)) {
        return found(withEquipment, MatchReason.exact);
      }
      final base = _byStem[stemmed(split.base)];
      if (base != null && hint.matches(base) && allowed(base)) {
        return found(base, MatchReason.exact);
      }
    }

    if (ranked.isEmpty) {
      return ExerciseMatch(
        externalName: name,
        status: MatchStatus.create,
        reason: MatchReason.none,
        suggestion: suggestion,
        isAssisted: assisted,
      );
    }
    final top = ranked.first;
    final lead = ranked.length == 1 ? double.infinity : top.score - ranked[1].score;
    final clear = top.coverage == 1 &&
        top.extra == 0 &&
        (hint?.equipment == null || hint!.matches(top.exercise)) &&
        lead >= clearLead;
    return found(top.exercise, MatchReason.similar, clear ? MatchStatus.matched : MatchStatus.check);
  }

  /// Library exercises sharing at least half of the name's words, best
  /// first.
  List<_Scored> _rank(_Split split, {required bool assisted}) {
    final terms = [
      for (final w in _words(split.base))
        if (!_stopWords.contains(w) && !_equipmentWords.contains(w)) w,
    ];
    if (terms.isEmpty) return const [];
    final compact = terms.join();
    final scored = <_Scored>[];
    for (final entry in _entries) {
      if (assisted && !entry.assisted) continue;
      var matched = 0;
      for (final t in terms) {
        if (entry.words.any((w) => _sameWord(w, t))) matched++;
      }
      // "Pull Up" is "Pullups", "Lat Pull Down" is "Lat Pulldown".
      if (compact.length >= 5 && entry.compact.contains(compact)) matched = terms.length;
      final coverage = matched / terms.length;
      if (coverage < 0.5) continue;
      // Words the name doesn't have: another variation. An equipment word
      // ("Dumbbell" Seated Box Jump) counts half.
      var extra = 0, equipmentWords = 0;
      for (final w in entry.words) {
        if (_stopWords.contains(w) || terms.any((t) => _sameWord(w, t))) continue;
        if (split.hint != null && split.hint!.word.split(' ').contains(w)) continue;
        if (compact.length >= 5 && compact.contains(w)) continue;
        _equipmentWords.contains(w) ? equipmentWords++ : extra++;
      }
      var score = 100 * coverage - 12 * extra - 6 * equipmentWords;
      final hint = split.hint;
      if (hint?.equipment != null) score += hint!.matches(entry.exercise) ? 25 : -25;
      if (entry.exercise.id.startsWith('seed-')) score += 5;
      if (entry.exercise.isArchived) score -= 30;
      if (entry.exercise.category == 'stretching') score -= 20;
      scored.add(_Scored(entry.exercise, score, coverage, extra + equipmentWords));
    }
    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0
          ? byScore
          : a.exercise.name.toLowerCase().compareTo(b.exercise.name.toLowerCase());
    });
    return scored;
  }

  static bool _sameWord(String a, String b) =>
      a == b || (b.length >= 4 && a.startsWith(b)) || (a.length >= 4 && b.startsWith(a));

  /// Lowercase words, punctuation dropped (letters of any script kept):
  /// "Pull-Up (Assisted)" is "pull up assisted".
  static String normalize(String s) => s
      .toLowerCase()
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r"['’]"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// [normalize] with each word's plural ending dropped and abbreviations
  /// spelled out: "DB Curls" and "Dumbbell Curl" are the same.
  static String stemmed(String s) => _words(s).join(' ');

  static String _sortedWords(String s) => (_words(s)..sort()).join(' ');

  static List<String> _words(String s) {
    final out = <String>[];
    var text = normalize(s);
    for (final MapEntry(key: phrase, value: meaning) in _phrases.entries) {
      text = text.replaceAll(RegExp('\\b$phrase\\b'), meaning);
    }
    for (final raw in text.split(' ')) {
      if (raw.isEmpty) continue;
      final w = _stem(raw);
      final expanded = _synonyms[w];
      if (expanded != null) {
        out.addAll(expanded.split(' '));
      } else {
        out.add(w);
      }
    }
    return out;
  }

  static String _stem(String w) {
    // "ups" in "push ups"; "abs" stays.
    if (w.length == 3 && w.endsWith('s') && w != 'abs') return w.substring(0, 2);
    if (w.length <= 3) return w;
    if (RegExp(r'(ss|sh|ch|x)es$').hasMatch(w)) return w.substring(0, w.length - 2);
    if (w.endsWith('ies') && w.length > 4) return '${w.substring(0, w.length - 3)}y';
    if (w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
    return w;
  }

  static const _synonyms = {
    'db': 'dumbbell',
    'bb': 'barbell',
    'kb': 'kettlebell',
    'bw': 'bodyweight',
    'ohp': 'overhead press',
    'rdl': 'romanian deadlift',
    'sldl': 'stiff leg deadlift',
    'flye': 'fly',
    'pullup': 'pull up',
    'pushup': 'push up',
    'chinup': 'chin up',
    'situp': 'sit up',
    'stepup': 'step up',
    'legged': 'leg',
  };

  /// Several words that name one thing.
  static const _phrases = {'pec deck': 'butterfly', 'pec fly': 'butterfly'};

  static const _stopWords = {'with', 'the', 'a', 'an', 'on', 'of', 'and', 'in', 'grip'};

  static const _equipmentWords = {
    'barbell', 'dumbbell', 'machine', 'cable', 'bodyweight', 'band', 'kettlebell', 'smith', //
    'ez', 'bar', 'lever', 'leverage', 'weighted', 'assisted',
  };

  static String? _validMuscle(String? value) =>
      MuscleGroups.all.contains(value) ? value : null;

  static String? _validEquipment(String? value) =>
      EquipmentTypes.all.contains(value) ? value : null;

  /// A muscle group from the name's words, for a new exercise; null when
  /// none of them says.
  static String? guessMuscleGroup(String name) {
    final text = ' ${stemmed(name)} ';
    bool any(List<String> keys) => keys.any((k) => text.contains(' $k '));
    // Most specific first: a "Leg Raise" is core, a "Shoulder Press" isn't
    // chest, a "Leg Curl" isn't arms.
    if (any(const ['crunch', 'plank', 'sit up', 'ab', 'abs', 'leg raise', 'knee raise', 'twist',
      'hollow', 'dead bug', 'v up', 'oblique', 'rollout', 'ab wheel', 'wood chop'])) {
      return MuscleGroups.core;
    }
    if (any(const ['shoulder', 'lateral raise', 'overhead press', 'delt', 'arnold', 'military',
      'front raise', 'upright row', 'face pull'])) {
      return MuscleGroups.shoulders;
    }
    // Cardio is filed under legs, as the library files it.
    if (any(const ['squat', 'lunge', 'leg', 'calf', 'deadlift', 'hip thrust', 'thrust', 'glute',
      'hamstring', 'quad', 'step up', 'adduction', 'abduction', 'adductor', 'abductor',
      'good morning', 'running', 'run', 'jog', 'jogging', 'walking', 'walk', 'cycling', 'bike',
      'treadmill', 'elliptical', 'stair', 'stairmaster', 'jump rope', 'sprint', 'hike'])) {
      return MuscleGroups.legs;
    }
    if (any(const ['row', 'pull', 'lat', 'chin up', 'shrug', 'pulldown', 'pullover',
      'back extension', 'hyperextension'])) {
      return MuscleGroups.back;
    }
    if (any(const ['lateral', 'raise'])) return MuscleGroups.shoulders;
    if (any(const ['curl', 'tricep', 'bicep', 'extension', 'skullcrusher', 'skull', 'kickback',
      'pushdown'])) {
      return MuscleGroups.arms;
    }
    if (any(const ['press', 'fly', 'bench', 'push up', 'chest', 'pec', 'dip', 'crossover'])) {
      return MuscleGroups.chest;
    }
    return null;
  }

  /// The equipment a new exercise's own words name ("Kettlebell Swing",
  /// "Bodyweight Squat"); null when none does.
  static String? equipmentIn(String name) {
    final words = normalize(name).split(' ');
    for (final w in const ['barbell', 'dumbbell', 'dumbbells', 'kettlebell', 'kettlebells', 'cable', 'machine',
      'band', 'bands', 'bodyweight']) {
      if (words.contains(w)) return _Hint.parse(w).equipment;
    }
    return null;
  }

  /// "Bench Press (Barbell)" is base "Bench Press" with a Barbell hint. A
  /// name without one may say its equipment itself ("Kettlebell Swing").
  static _Split _split(String name) {
    final m = RegExp(r'^(.*?)\s*\(([^)]+)\)\s*$').firstMatch(name.trim());
    if (m == null || m[1]!.trim().isEmpty) {
      final words = normalize(name).split(' ');
      for (final w in const ['barbell', 'dumbbell', 'kettlebell', 'cable', 'machine', 'band']) {
        if (words.contains(w)) return (base: name.trim(), hint: _Hint.parse(w, fromName: true));
      }
      return (base: name.trim(), hint: null);
    }
    return (base: m[1]!.trim(), hint: _Hint.parse(m[2]!));
  }
}

typedef _Split = ({String base, _Hint? hint});

/// What "(Barbell)", "(Cable - Straight Bar)" or "(Assisted)" says about
/// the equipment.
class _Hint {
  const _Hint(this.word,
      {this.equipment, this.smith = false, this.assisted = false, this.fromName = false});

  /// The hint as words, for "Equipment Name" queries.
  final String word;

  /// The library's equipment type, when the hint names one.
  final String? equipment;
  final bool smith;
  final bool assisted;

  /// Read from the name's own words, not a "(...)" suffix.
  final bool fromName;

  static _Hint parse(String text, {bool fromName = false}) {
    // "Cable - Straight Bar" is a cable exercise.
    final first = text.split(RegExp(r'\s+-\s+|/')).first.trim();
    final word = ExerciseMatcher.normalize(first);
    final hint = _parse(word);
    return fromName
        ? _Hint(hint.word,
            equipment: hint.equipment, smith: hint.smith, assisted: hint.assisted, fromName: true)
        : hint;
  }

  static _Hint _parse(String word) {
    return switch (word) {
      'barbell' || 'olympic bar' => _Hint(word, equipment: 'Barbell'),
      'trap bar' || 'hex bar' => _Hint(word, equipment: 'Other'),
      'dumbbell' || 'dumbbells' => const _Hint('dumbbell', equipment: 'Dumbbell'),
      'machine' || 'plate loaded' || 'lever' || 'leverage' => _Hint(word, equipment: 'Machine'),
      'smith machine' || 'smith' => const _Hint('smith machine', equipment: 'Machine', smith: true),
      'cable' => const _Hint('cable', equipment: 'Cable'),
      'bodyweight' || 'body weight' || 'body only' => const _Hint('bodyweight', equipment: 'Bodyweight'),
      'band' || 'bands' || 'resistance band' => const _Hint('band', equipment: 'Band'),
      'kettlebell' || 'kettlebells' => const _Hint('kettlebell', equipment: 'Kettlebell'),
      'ez bar' || 'ez curl bar' || 'ez' => const _Hint('ez bar', equipment: 'EZ bar'),
      'medicine ball' => const _Hint('medicine ball', equipment: 'Medicine ball'),
      'stability ball' || 'exercise ball' || 'swiss ball' =>
        const _Hint('exercise ball', equipment: 'Exercise ball'),
      // Added weight on a bodyweight move.
      'weighted' => const _Hint('weighted', equipment: 'Bodyweight'),
      // An assistance machine (or band): the weight helps.
      'assisted' => const _Hint('assisted', equipment: 'Machine', assisted: true),
      _ => _Hint(word),
    };
  }

  bool matches(Exercise e) {
    if (smith) return e.name.toLowerCase().contains('smith');
    if (equipment == 'Bodyweight' && word == 'weighted') {
      return e.isBodyweight || e.name.toLowerCase().contains('weighted');
    }
    return equipment == null || e.equipmentType == equipment;
  }
}

/// A library exercise, prepared for matching.
class _Entry {
  _Entry(this.exercise)
      : words = ExerciseMatcher._words(exercise.name),
        stem = ExerciseMatcher.stemmed(exercise.name),
        assisted = isAssistedName(exercise.name) {
    compact = words.join();
  }

  final Exercise exercise;
  final List<String> words;
  final String stem;
  final bool assisted;
  late final String compact;

  static bool isAssistedName(String name) => name.toLowerCase().contains('assist');
}

class _Scored {
  const _Scored(this.exercise, this.score, this.coverage, this.extra);
  final Exercise exercise;
  final double score;

  /// The share of the name's words it has.
  final double coverage;

  /// Words it has that the name doesn't.
  final int extra;
}
