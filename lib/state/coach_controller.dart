import 'package:flutter/foundation.dart';

import '../services/cloud/coach_api.dart';

/// The coach's side of a link: make an invite, remove a client. Both go
/// through the server (a coach never writes under a client's account or to
/// the link itself), so both need the network and fail within the API's
/// timeout with [error] set. Later coach plans add to this.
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
