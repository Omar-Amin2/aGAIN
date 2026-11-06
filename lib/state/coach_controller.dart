import 'package:flutter/foundation.dart';

import '../models/checkin.dart';
import '../models/coach_program.dart';
import '../services/cloud/coach_api.dart';

/// The coach's side of a link: make an invite, remove a client, send a
/// program, keep templates. All go through the server (a coach never writes
/// under a client's account or to the link itself), so all need the network
/// and fail within the API's timeout with [error] set.
class CoachController extends ChangeNotifier {
  CoachController({required CoachApi api}) : _api = api;

  final CoachApi _api;
  CoachApiError? _error;
  var _busy = false;
  var _disposed = false;

  /// What went wrong with the last call; null after one that worked.
  CoachApiError? get error => _error;
  bool get busy => _busy;

  /// A new single-use invite, good for 7 days; null if it failed.
  Future<CoachInvite?> invite() => _run(_api.createInvite);

  /// Ends the link [linkId]. The client keeps everything they logged.
  Future<bool> remove(String linkId) async {
    final ok = await _run(() async {
      await _api.end(linkId);
      return true;
    });
    return ok ?? false;
  }

  /// Turns the pushes for [linkId] on or off ([workouts], [prs]; null stays).
  /// Answers what the server stored, or what went wrong with this very call
  /// (so a later call can't blank it). Unlike the other calls it is not held
  /// back by a call in flight, nor does it set [busy] or [error]: the coach
  /// may flip switches quickly, and the screen decides which answer is the
  /// last tap's.
  Future<({({bool workouts, bool prs})? stored, CoachApiError? error})> setNotify(
    String linkId, {
    bool? workouts,
    bool? prs,
  }) async {
    try {
      return (stored: await _api.setNotify(linkId, workouts: workouts, prs: prs), error: null);
    } on Object catch (e) {
      debugPrint('Coach call failed: $e');
      // The API turns every failure into a CoachApiException; anything else is ours.
      return (stored: null, error: e is CoachApiException ? e.error : CoachApiError.server);
    }
  }

  /// Sends [p] to client [clientUid]; the send's id, null if it failed.
  Future<String?> sendProgram(String clientUid, CoachProgramPayload p) =>
      _run(() => _api.sendProgram(clientUid, p));

  /// Asks [clientUid] for a check-in [now], sets a weekly [repeat] or clears
  /// it ([stopRepeat]); see [CoachApi.requestCheckin]. The new request's id
  /// (null without [now]) and the repeat as stored; null if it failed.
  Future<({String? id, CheckinRepeatInfo? repeat})?> requestCheckin(
    String clientUid, {
    Set<CheckinPart> parts = const {},
    bool now = false,
    ({int weekday, int minute, String tz})? repeat,
    bool stopRepeat = false,
  }) => _run(
    () => _api.requestCheckin(clientUid, parts: parts, now: now, repeat: repeat, stopRepeat: stopRepeat),
  );

  /// Reads the coach's [pdf] into a program on the server
  /// ([CoachApi.importPlan]); null if it failed.
  Future<ImportedPlan?> importPlan(Uint8List pdf) => _run(() => _api.importPlan(pdf));

  /// Saves [p] as a template (over template [id] when given); its id, null
  /// if it failed.
  Future<String?> saveTemplate(CoachProgramPayload p, {String? id}) => _run(() => _api.saveTemplate(p, id: id));

  Future<bool> deleteTemplate(String id) async {
    final ok = await _run(() async {
      await _api.deleteTemplate(id);
      return true;
    });
    return ok ?? false;
  }

  /// Runs [op], keeping [busy] and [error]; null when it failed.
  Future<T?> _run<T>(Future<T> Function() op) async {
    if (_busy) return null;
    _busy = true;
    _error = null;
    _notify();
    try {
      return await op();
    } on Object catch (e) {
      debugPrint('Coach call failed: $e');
      // The API turns every failure into a CoachApiException; anything else is ours.
      _error = e is CoachApiException ? e.error : CoachApiError.server;
    } finally {
      _busy = false;
      _notify();
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
