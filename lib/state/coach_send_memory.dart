import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the coach last sent each client from the program editor: its name,
/// days a week and the coach's own routines it was made of, so the editor
/// opens on them for the next version. And a PDF import for the client
/// (coach-4 T12): the server's answer until Open in the editor
/// ([pendingImport]), then the days made from it while the coach checks
/// them ([importing]); a send from the editor clears both.
///
/// Under `coach.sent.<linkId>`, `coach.import.<linkId>` and
/// `coach.import.pending.<linkId>`, which no backup claims
/// ([PreferencePolicy]): they are this phone's, about this phone's routines.
/// It reads prefs on each call and tells its listeners of a change.
class CoachSendMemory extends ChangeNotifier {
  CoachSendMemory(this._prefs);

  final SharedPreferences _prefs;

  static String keyFor(String linkId) => 'coach.sent.$linkId';
  static String importKeyFor(String linkId) => 'coach.import.$linkId';
  static String pendingImportKeyFor(String linkId) => 'coach.import.pending.$linkId';

  static const clientFoldersKey = 'coach.clientFolders';

  /// The names of the folders ("For Mona") the coach's days for a client are
  /// made in. They are the client's, not the coach's own training, so the
  /// Programs tab leaves them out.
  Set<String> get clientFolders => {...?_prefs.getStringList(clientFoldersKey)};

  Future<void> keepClientFolder(String name) async {
    final all = clientFolders;
    if (!all.add(name)) return;
    await _prefs.setStringList(clientFoldersKey, all.toList());
    notifyListeners();
  }

  /// Null when nothing was sent from this phone, or it can't be read.
  ({String name, int? daysPerWeek, List<String> dayIds})? lastSent(String linkId) => _read(keyFor(linkId));

  Future<void> remember(String linkId, {required String name, int? daysPerWeek, required List<String> dayIds}) =>
      _write(keyFor(linkId), name: name, daysPerWeek: daysPerWeek, dayIds: dayIds);

  /// The imported program being checked: the routines made from it. Null
  /// when there is none, or it can't be read.
  ({String name, int? daysPerWeek, List<String> dayIds})? importing(String linkId) => _read(importKeyFor(linkId));

  Future<void> keepImport(String linkId, {required String name, int? daysPerWeek, required List<String> dayIds}) =>
      _write(importKeyFor(linkId), name: name, daysPerWeek: daysPerWeek, dayIds: dayIds);

  Future<void> clearImport(String linkId) => _remove(importKeyFor(linkId));

  /// Links whose import is with the server now: in memory only, as the call
  /// itself is. A screen opened meanwhile shows it reading rather than start
  /// a second import, which would be counted too.
  final _reading = <String>{};

  bool importReading(String linkId) => _reading.contains(linkId);

  /// Marks [linkId]'s import as with the server; false when one already is.
  bool startImport(String linkId) {
    if (!_reading.add(linkId)) return false;
    notifyListeners();
    return true;
  }

  void endImport(String linkId) {
    if (_reading.remove(linkId)) notifyListeners();
  }

  /// The server's answer to an import not yet opened in the editor
  /// (`ImportedPlan.toJson`): an import is counted, so a closed app mustn't
  /// lose it. Null when there is none, or it can't be read.
  Map<String, Object?>? pendingImport(String linkId) {
    final raw = _prefs.getString(pendingImportKeyFor(linkId));
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, Object?>;
    } catch (e) {
      debugPrint('Ignoring the import kept: $e');
      return null;
    }
  }

  Future<void> keepPendingImport(String linkId, Map<String, Object?> json) async {
    await _prefs.setString(pendingImportKeyFor(linkId), jsonEncode(json));
    notifyListeners();
  }

  Future<void> clearPendingImport(String linkId) => _remove(pendingImportKeyFor(linkId));

  /// The record under [key]: a program's name, days a week and day ids.
  ({String name, int? daysPerWeek, List<String> dayIds})? _read(String key) {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return (
        name: json['name']! as String,
        daysPerWeek: json['daysPerWeek'] as int?,
        dayIds: [for (final id in json['dayIds']! as List<Object?>) id! as String],
      );
    } catch (e) {
      debugPrint('Ignoring $key: $e');
      return null;
    }
  }

  Future<void> _write(String key, {required String name, int? daysPerWeek, required List<String> dayIds}) async {
    await _prefs.setString(key, jsonEncode({'name': name, 'daysPerWeek': daysPerWeek, 'dayIds': dayIds}));
    notifyListeners();
  }

  Future<void> _remove(String key) async {
    await _prefs.remove(key);
    notifyListeners();
  }
}
