import 'package:flutter/foundation.dart';

import '../db/repositories/checkin_repository.dart';
import '../models/checkin.dart';

/// The check-ins this phone holds, answered here or pulled from the account:
/// newest first. A few a week at most, so [load] reads them all. Sync reloads
/// it after a pull that changed any (`SyncController`).
class CheckinStore extends ChangeNotifier {
  CheckinStore(this._repo);

  final CheckinRepository _repo;
  List<Checkin> _all = const [];

  /// Every check-in, newest first.
  List<Checkin> get all => _all;

  /// The check-in that answered request [requestId]; null when there is none.
  Checkin? forRequest(String requestId) {
    for (final c in _all) {
      if (c.requestId == requestId) return c;
    }
    return null;
  }

  /// Saves [c] and reads the list again. Throws as
  /// [CheckinRepository.insert] does.
  Future<void> add(Checkin c) async {
    await _repo.insert(c);
    await load();
  }

  /// Reads everything again: at launch, after a sync pull and after an erase.
  Future<void> load() async {
    _all = List.unmodifiable(await _repo.all());
    notifyListeners();
  }
}
