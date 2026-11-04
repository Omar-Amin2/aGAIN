import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the coach last sent each client from the program editor: its name,
/// days a week and the coach's own routines it was made of, so the editor
/// opens on them for the next version.
///
/// Under `coach.sent.<linkId>`, which no backup claims ([PreferencePolicy]):
/// it is this phone's, about this phone's routines.
class CoachSendMemory {
  CoachSendMemory(this._prefs);

  final SharedPreferences _prefs;

  static String keyFor(String linkId) => 'coach.sent.$linkId';

  /// Null when nothing was sent from this phone, or it can't be read.
  ({String name, int? daysPerWeek, List<String> dayIds})? lastSent(String linkId) {
    final raw = _prefs.getString(keyFor(linkId));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return (
        name: json['name']! as String,
        daysPerWeek: json['daysPerWeek'] as int?,
        dayIds: [for (final id in json['dayIds']! as List<Object?>) id! as String],
      );
    } catch (e) {
      debugPrint('Ignoring what was last sent: $e');
      return null;
    }
  }

  Future<void> remember(String linkId, {required String name, int? daysPerWeek, required List<String> dayIds}) =>
      _prefs.setString(keyFor(linkId), jsonEncode({'name': name, 'daysPerWeek': daysPerWeek, 'dayIds': dayIds}));
}
