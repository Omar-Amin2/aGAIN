import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/routine_exercise.dart';

/// A routine being built, as the builder had it when the app went to the
/// background (F69): its name, its exercises as Save would write them, and
/// its rest. Building a routine is the app's longest form, often done
/// beside another app, which is when the system ends a process it needs the
/// memory of; this brings the work back after a cold start.
class BuilderDraft {
  const BuilderDraft({
    required this.routineId,
    required this.name,
    required this.items,
    required this.isNew,
    required this.routineRest,
    required this.restFollowsSettings,
    required this.openedAs,
    required this.savedAt,
  });

  factory BuilderDraft.fromJson(Map<String, Object?> json) => BuilderDraft(
        routineId: json['routine_id'] as String?,
        name: json['name'] as String,
        items: [
          for (final i in json['items'] as List) RoutineExercise.fromMap((i as Map).cast<String, Object?>()),
        ],
        isNew: (json['is_new'] as List).cast<bool>(),
        routineRest: json['routine_rest'] as int,
        restFollowsSettings: json['rest_follows_settings'] as bool,
        openedAs: json['opened_as'] as String,
        savedAt: DateTime.fromMillisecondsSinceEpoch(json['saved_at'] as int),
      );

  /// The routine it edits; null for a new one.
  final String? routineId;
  final String name;

  /// Each card's item, in order: kept ones under their ids.
  final List<RoutineExercise> items;

  /// For each of [items], whether it was added in the builder (saved under
  /// a new id).
  final List<bool> isNew;
  final int routineRest;
  final bool restFollowsSettings;

  /// The routine as the builder opened it ([fingerprint]): when it no
  /// longer reads so, it changed since (a workout's progression, a sync, a
  /// restore), and restoring over it is the lifter's choice.
  final String openedAs;
  final DateTime savedAt;

  /// [name] and [items] as one string to compare: what [openedAs] holds.
  static String fingerprint(String name, List<RoutineExercise> items) =>
      jsonEncode([name, for (final i in items) i.toMap()]);

  /// It as a new routine (its routine deleted since, or kept as a copy):
  /// every exercise saved under a new id.
  BuilderDraft asNew({String? name}) => BuilderDraft(
        routineId: null,
        name: name ?? this.name,
        items: items,
        isNew: [for (final _ in items) true],
        routineRest: routineRest,
        restFollowsSettings: restFollowsSettings,
        openedAs: '',
        savedAt: savedAt,
      );

  Map<String, Object?> toJson() => {
        'routine_id': routineId,
        'name': name,
        'items': [for (final i in items) i.toMap()],
        'is_new': isNew,
        'routine_rest': routineRest,
        'rest_follows_settings': restFollowsSettings,
        'opened_as': openedAs,
        'saved_at': savedAt.millisecondsSinceEpoch,
      };
}

/// The one [BuilderDraft] slot (`builder.draft`): one builder is open at a
/// time, and a slot per routine would leave keys behind its delete. On
/// this phone only: a backup leaves `builder.*` out (`PreferencesSection`)
/// and Erase all data clears it.
class BuilderDraftStore extends ChangeNotifier {
  BuilderDraftStore(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'builder.draft';

  /// The draft kept; null when there is none, or it can't be read.
  BuilderDraft? get draft {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      return BuilderDraft.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (e) {
      debugPrint('Ignoring the routine builder draft: $e');
      return null;
    }
  }

  Future<void> save(BuilderDraft draft) async {
    await _prefs.setString(key, jsonEncode(draft.toJson()));
    notifyListeners();
  }

  Future<void> clear() async {
    if (!_prefs.containsKey(key)) return;
    await _prefs.remove(key);
    notifyListeners();
  }
}
