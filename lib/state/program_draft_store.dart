import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A program being made or edited, as the program editor had it when the
/// app went to the background (F69, as the builder's `BuilderDraft`): its
/// name, its days in order and its days a week. The routines a day is are
/// saved by the builder as it closes, so only the program's own fields are
/// kept here.
class ProgramDraft {
  const ProgramDraft({
    required this.programId,
    required this.name,
    required this.days,
    required this.daysPerWeek,
    required this.made,
    required this.openedAs,
    required this.savedAt,
  });

  factory ProgramDraft.fromJson(Map<String, Object?> json) => ProgramDraft(
        programId: json['program_id'] as String?,
        name: json['name'] as String,
        days: (json['days'] as List).cast<String>(),
        daysPerWeek: json['days_per_week'] as int?,
        made: (json['made'] as List).cast<String>(),
        openedAs: json['opened_as'] as String,
        savedAt: DateTime.fromMillisecondsSinceEpoch(json['saved_at'] as int),
      );

  /// The program it edits; null for a new one.
  final String? programId;
  final String name;

  /// The days, as routine ids, day 1 first.
  final List<String> days;
  final int? daysPerWeek;

  /// Routines the builder made from the editor (they stay if it is
  /// discarded, which its question says).
  final List<String> made;

  /// The program as the editor opened it ([fingerprint]); '' for a new
  /// one. When the program no longer reads so (a sync, a restore, another
  /// edit), the draft is stale and isn't offered.
  final String openedAs;
  final DateTime savedAt;

  /// A program's [name], [days] and [daysPerWeek] as one string to
  /// compare: what [openedAs] holds.
  static String fingerprint(String name, List<String> days, int? daysPerWeek) =>
      jsonEncode([name, days, daysPerWeek]);

  Map<String, Object?> toJson() => {
        'program_id': programId,
        'name': name,
        'days': days,
        'days_per_week': daysPerWeek,
        'made': made,
        'opened_as': openedAs,
        'saved_at': savedAt.millisecondsSinceEpoch,
      };
}

/// The one [ProgramDraft] slot (`builder.programDraft`), as the builder's
/// `builder.draft`: one editor is open at a time. On this phone only: a
/// backup leaves `builder.*` out (`PreferencesSection`) and Erase all data
/// clears it.
class ProgramDraftStore extends ChangeNotifier {
  ProgramDraftStore(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'builder.programDraft';

  /// The draft kept; null when there is none, or it can't be read.
  ProgramDraft? get draft {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      return ProgramDraft.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (e) {
      debugPrint('Ignoring the program editor draft: $e');
      return null;
    }
  }

  Future<void> save(ProgramDraft draft) async {
    await _prefs.setString(key, jsonEncode(draft.toJson()));
    notifyListeners();
  }

  Future<void> clear() async {
    if (!_prefs.containsKey(key)) return;
    await _prefs.remove(key);
    notifyListeners();
  }
}
