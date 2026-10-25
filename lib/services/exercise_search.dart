import '../models/exercise.dart';
import '../models/muscle.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../l10n/ar_catalog.dart';
import '../l10n/ar_exercises.dart';

/// How the library lists what it finds (the sort sheet).
enum LibrarySort {
  /// Best match first, then what the lifter does most. With no search: the
  /// lifter's exercises, the common lifts, then A–Z with stretches, jumps
  /// and cardio last.
  relevance('Relevance'),
  az('A–Z'),

  /// Last done first; never done after, best match first.
  recent('Recently used');

  const LibrarySort(this.label);
  final String label;
}

/// How much the lifter has used an exercise, for ranking and "Recent".
class ExerciseUsage {
  const ExerciseUsage({this.sessions = 0, this.lastUsed, this.inRoutine = false});

  /// Finished workouts it was logged in.
  final int sessions;

  /// When it was last logged in a finished workout.
  final DateTime? lastUsed;

  /// In one of the lifter's routines (planned, maybe not done yet).
  final bool inRoutine;

  /// What the library knows from history: every exercise with a set in a
  /// finished workout in [finished], and every one in [routineExerciseIds].
  static Map<String, ExerciseUsage> from({
    required Iterable<WorkoutSession> finished,
    required Map<String, List<SetEntry>> setsBySession,
    Iterable<String> routineExerciseIds = const [],
  }) {
    final counts = <String, int>{};
    final last = <String, DateTime>{};
    for (final s in finished) {
      if (!s.isFinished || s.isDeleted) continue;
      for (final id in {for (final e in setsBySession[s.id] ?? const <SetEntry>[]) e.exerciseId}) {
        counts[id] = (counts[id] ?? 0) + 1;
        final seen = last[id];
        if (seen == null || s.date.isAfter(seen)) last[id] = s.date;
      }
    }
    final planned = routineExerciseIds.toSet();
    return {
      for (final id in {...counts.keys, ...planned})
        id: ExerciseUsage(
          sessions: counts[id] ?? 0,
          lastUsed: last[id],
          inRoutine: planned.contains(id),
        ),
    };
  }
}

/// The library's search engine: an index of every exercise's name, muscle
/// and equipment, built once per library change, so each keystroke is a
/// scan of small precomputed lists (well under 2 ms for the ~880 bundled
/// exercises).
///
/// An exercise matches when every word of the query is found, as a prefix
/// or by its stem ("lunges" finds "Lunge"), in its name, muscle group or
/// equipment; or when the query run together (5 letters or more) is inside
/// the name run together ("pull up" finds "Pullups", "lat pull down" finds
/// "Lat Pulldown"); or when either holds after [synonyms] ("rdl" is Romanian
/// Deadlift). Results are ranked by how well the name matches, then by how
/// much the lifter uses the exercise.
class ExerciseSearch {
  ExerciseSearch(Iterable<Exercise> exercises)
      : _entries = [for (final e in exercises) _Entry(e)],
        _arabic = {
          for (final e in exercises)
            if (!e.isCustom && arExerciseNames.containsKey(e.id)) e.id: _Entry(e, as: arExerciseNames[e.id]),
        };

  final List<_Entry> _entries;

  /// The library's common exercises under their Arabic names too (P8 l10n),
  /// so either script finds them in either language.
  final Map<String, _Entry> _arabic;

  /// Gym shorthand, typed → meant. Whole words only: "db" is Dumbbell, but
  /// "dbl" is just a prefix. Keys of two words win over one ("pec deck"
  /// before "pec").
  static const synonyms = <String, String>{
    'rdl': 'romanian deadlift',
    'sldl': 'stiff legged deadlift',
    'dl': 'deadlift',
    'ohp': 'overhead press',
    'ohs': 'overhead squat',
    'bp': 'bench press',
    'cgbp': 'close grip bench press',
    'ghr': 'glute ham raise',
    'hspu': 'handstand push up',
    'db': 'dumbbell',
    'bb': 'barbell',
    'kb': 'kettlebell',
    'ez': 'ez bar',
    'bw': 'bodyweight',
    // The library's names for two lifts gyms call otherwise (owner, 25 Oct:
    // "dumbbell skull crusher" and "dumbbell overhead press" found nothing).
    'skull crusher': 'lying tricep extension',
    'skullcrusher': 'lying tricep extension',
    'skullcrushers': 'lying tricep extension',
    'overhead press': 'shoulder press',
    'pec deck': 'butterfly',
    'pecdeck': 'butterfly',
    'pec fly': 'butterfly',
    'pec': 'chest',
    'pecs': 'chest',
    'abs': 'core',
    // What a prefix or a stem doesn't reach of the muscles indexed: "quads"
    // is the Quads label, "hams" and "tris" their stems' prefixes.
    'delts': 'shoulders',
    'bis': 'biceps',
    'calf': 'calves',
  };

  /// Leading words that say what the exercise is done with, not what it
  /// is: "Barbell Lunge" starts, for ranking, at "Lunge".
  static const _equipmentWords = {
    'barbell',
    'dumbbell',
    'cable',
    'kettlebell',
    'machine',
    'smith',
    'band',
    'bodyweight',
    'ez',
    'bar',
  };

  /// Library categories that aren't lifts: listed after the lifts that
  /// match as well.
  static const _otherCategories = {'stretching', 'plyometrics', 'cardio', 'strongman'};

  /// Lowercase words, ignoring punctuation: "One-Arm Row" -> [one, arm, row];
  /// "Farmer's Walk" -> [farmers, walk]. Letters and digits of any script
  /// count, so an Arabic or accented name has words too ("Développé" ->
  /// [développé]); combining marks (Arabic short vowels, a decomposed
  /// accent) are dropped, so a search typed with or without them meets.
  static List<String> words(String s) => s
      .toLowerCase()
      .replaceAll("'", '')
      .replaceAll('’', '')
      .replaceAll(_marks, '')
      // Arabic as people type it: any alef, ta marbuta as ha, alef
      // maqsura as ya, no tatweel.
      .replaceAll(_alef, 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll('ـ', '')
      .split(_separators)
      .where((w) => w.isNotEmpty)
      .toList();

  static final _marks = RegExp(r'\p{Mn}', unicode: true);
  static final _alef = RegExp('[أإآٱ]');
  static final _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// A word without its plural ending, so a search and a name meet halfway:
  /// lunges → lunge, presses → press, crunches → crunch, flies and flyes →
  /// fly, biceps → bicep. Words of 3 letters or fewer stay as they are.
  static String stem(String w) {
    if (w.length <= 3) return w;
    String s;
    if (w.endsWith('ies') && w.length > 4) {
      s = '${w.substring(0, w.length - 3)}y';
    } else if (w.endsWith('sses')) {
      s = w.substring(0, w.length - 2);
    } else if (w.endsWith('ss') || w.endsWith('us') || w.endsWith('is')) {
      s = w;
    } else if (w.endsWith('ches') || w.endsWith('shes') || w.endsWith('xes') || w.endsWith('zes')) {
      s = w.substring(0, w.length - 2);
    } else if (w.endsWith('s')) {
      s = w.substring(0, w.length - 1);
    } else {
      s = w;
    }
    return s == 'flye' ? 'fly' : s;
  }

  /// [terms] with every synonym replaced, or null when there is none.
  static List<String>? _expand(List<String> terms) {
    final out = <String>[];
    var changed = false;
    for (var i = 0; i < terms.length;) {
      final pair = i + 1 < terms.length ? synonyms['${terms[i]} ${terms[i + 1]}'] : null;
      final one = synonyms[terms[i]];
      if (pair != null) {
        out.addAll(pair.split(' '));
        i += 2;
        changed = true;
      } else if (one != null) {
        out.addAll(one.split(' '));
        i += 1;
        changed = true;
      } else {
        out.add(terms[i]);
        i += 1;
      }
    }
    return changed ? out : null;
  }

  /// What [search]'s `boost` adds to a match's score: more than a word
  /// matched by its stem rather than exactly (15) or a shorter name (5 a
  /// word), less than a word in the name rather than only in the muscle
  /// or equipment (50), an exact name (100) or an exercise the lifter has
  /// done (100+). So a boosted match outranks an equally good one, and
  /// never a clearly better one or one the lifter uses.
  static const boostScore = 25;

  /// The exercises that match [query] and [where], in [sort] order.
  /// Archived exercises are left out unless [includeArchived]. [usage]
  /// ranks what the lifter does above what they don't, and orders
  /// [LibrarySort.recent]. A relevance sort lifts the exercises in [boost]
  /// by [boostScore] (a Beginner's search: beginner-friendly results and
  /// their own first, among matches about as good); A–Z and "Recently
  /// used" ignore it, as the lifter chose that order.
  List<Exercise> search({
    String query = '',
    bool Function(Exercise e)? where,
    Map<String, ExerciseUsage> usage = const {},
    LibrarySort sort = LibrarySort.relevance,
    bool includeArchived = false,
    Set<String>? boost,
  }) {
    final terms = words(query);
    // Text with no letters or digits ("-", "!!") is a search that matches
    // nothing, not a return to browsing everything.
    if (terms.isEmpty && query.trim().isNotEmpty) return const [];
    final queries = [
      _Query(terms),
      if (_expand(terms) case final expanded?) _Query(expanded),
    ];
    final scored = <(Exercise, int)>[];
    for (final entry in _entries) {
      final e = entry.exercise;
      if (!includeArchived && e.isArchived) continue;
      if (where != null && !where(e)) continue;
      int? best;
      if (terms.isEmpty) {
        // Browsing: the common lifts first, then A–Z, stretches last.
        best = entry.kindBias;
      } else {
        for (final q in queries) {
          final s = entry.match(q);
          if (s != null && (best == null || s > best)) best = s - 5 * entry.name.length;
        }
        if (_arabic[e.id] case final ar?) {
          final s = ar.match(queries.first);
          if (s != null && (best == null || s - 5 * ar.name.length > best)) best = s - 5 * ar.name.length;
        }
        if (best == null) continue;
        best += entry.kindBias;
      }
      final boosted = sort == LibrarySort.relevance && (boost?.contains(e.id) ?? false);
      scored.add((e, best + _usageScore(usage[e.id]) + (boosted ? boostScore : 0)));
    }

    int byName((Exercise, int) a, (Exercise, int) b) =>
        a.$1.displayName.toLowerCase().compareTo(b.$1.displayName.toLowerCase());
    int byScore((Exercise, int) a, (Exercise, int) b) {
      final c = b.$2.compareTo(a.$2);
      return c != 0 ? c : byName(a, b);
    }

    switch (sort) {
      case LibrarySort.relevance:
        scored.sort(byScore);
      case LibrarySort.az:
        scored.sort(byName);
      case LibrarySort.recent:
        scored.sort((a, b) {
          final la = usage[a.$1.id]?.lastUsed;
          final lb = usage[b.$1.id]?.lastUsed;
          if (la != null && lb != null && la != lb) return lb.compareTo(la);
          if ((la == null) != (lb == null)) return la == null ? 1 : -1;
          return byScore(a, b);
        });
    }
    return [for (final (e, _) in scored) e];
  }

  /// Done before outranks every other signal but an exact name; planned in
  /// a routine counts for a little less.
  static int _usageScore(ExerciseUsage? u) {
    if (u == null) return 0;
    if (u.sessions > 0) return 100 + 5 * (u.sessions < 10 ? u.sessions : 10);
    return u.inRoutine ? 60 : 0;
  }
}

/// A query's words, ready to compare with an [_Entry].
class _Query {
  _Query(this.terms)
      : stems = [for (final t in terms) ExerciseSearch.stem(t)],
        compact = terms.join();

  final List<String> terms;
  final List<String> stems;

  /// The query run together: "pull up" -> "pullup".
  final String compact;

  late final String compactStem = stems.join();
}

/// One exercise as the search sees it, precomputed.
class _Entry {
  /// Its primary muscles, stored, in English and in Arabic: "hamstring"
  /// finds the leg curls and the Romanian deadlift, not only names with
  /// the word. Not the secondary ones, which would make "biceps" every
  /// row and pull.
  static String _muscles(Exercise e) => [
        for (final m in e.primaryMuscleList) '${m.dbName} ${m.englishLabel} ${arCatalog[m.englishLabel] ?? ''}',
      ].join(' ');

  /// [as], a name to search it by in place of its own (its Arabic one).
  _Entry(this.exercise, {String? as})
      : name = ExerciseSearch.words(as ?? exercise.name),
        // The muscle and equipment in Arabic too: "صدر" finds the chest's.
        meta = ExerciseSearch.words('${exercise.muscleGroup} ${exercise.equipmentType} '
            '${arCatalog[exercise.muscleGroup] ?? ''} ${arCatalog[exercise.equipmentType] ?? ''} '
            '${_muscles(exercise)}') {
    nameStems = [for (final w in name) ExerciseSearch.stem(w)];
    metaStems = [for (final w in meta) ExerciseSearch.stem(w)];
    compact = name.join();
    compactStem = nameStems.join();
    final lead = [
      for (var i = 0; i < name.length; i++)
        if (!ExerciseSearch._equipmentWords.contains(name[i])) i,
    ];
    leadIndex = lead.isEmpty ? -1 : lead.first;
    // The original ten (Back Squat, Bench Press...) are the lifts most
    // people mean; the library's stretches and jumps the least.
    kindBias = (exercise.id.startsWith('seed-') ? 50 : 0) -
        (ExerciseSearch._otherCategories.contains(exercise.category) ? 30 : 0);
  }

  final Exercise exercise;
  final List<String> name;
  final List<String> meta;
  late final List<String> nameStems;
  late final List<String> metaStems;
  late final String compact;
  late final String compactStem;

  /// The first name word that isn't equipment; -1 when there is none.
  late final int leadIndex;

  /// Ranking by what kind of exercise it is, whatever the query.
  late final int kindBias;

  /// How well [q] matches, or null if it doesn't.
  int? match(_Query q) {
    if (q.terms.isEmpty) return 0;
    var words = 0;
    var inName = true;
    var allFound = true;
    for (var i = 0; i < q.terms.length; i++) {
      final t = q.terms[i];
      final s = q.stems[i];
      var quality = -1;
      for (var k = 0; k < name.length && quality < 3; k++) {
        final w = name[k];
        final ws = nameStems[k];
        if (t == w) {
          quality = 3;
        } else if (s == ws) {
          if (quality < 2) quality = 2;
        } else if (w.startsWith(t) || w.startsWith(s) || ws.startsWith(s)) {
          if (quality < 1) quality = 1;
        }
      }
      if (quality < 0) {
        inName = false;
        var found = false;
        for (var k = 0; k < meta.length && !found; k++) {
          found = meta[k].startsWith(t) || meta[k].startsWith(s) || metaStems[k].startsWith(s);
        }
        if (!found) {
          allFound = false;
          break;
        }
        quality = 0;
      }
      words += const [0, 5, 15, 30][quality];
    }
    final runTogether = q.compact.length >= 5 &&
        (compact.contains(q.compact) || compactStem.contains(q.compactStem));
    if (!allFound && !runTogether) return null;

    var score = allFound ? words + (inName ? 20 : 0) : 10;
    if (compactStem == q.compactStem) score += 100; // the name itself
    if (leadIndex >= 0) {
      final lead = name[leadIndex];
      final first = q.stems.first;
      if (lead.startsWith(first) || nameStems[leadIndex].startsWith(first)) score += 10;
    }
    return score;
  }
}
