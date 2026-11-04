import 'dart:async';

import '../../models/coach_program.dart';

/// The live view of the programs coaches send (`users/{client}/coachPrograms`).
/// The coach sends and the client accepts through [CoachApi]; this only reads.
abstract interface class CoachPrograms {
  /// The sends of [clientUid] still waiting to be started, as they change.
  Stream<List<PendingProgram>> pendingFor(String clientUid);

  /// The newest send of link [linkId] to [clientUid], whatever became of it;
  /// null when there is none.
  Stream<PendingProgram?> latestSent(String clientUid, String linkId);
}

/// The coach's saved programs (`coaches/{coach}/templates`).
abstract interface class CoachTemplates {
  Stream<List<CoachTemplate>> of(String coachUid);
}

/// In memory. Live like [FakeCoachLinks]: a watch emits now and on each change.
class FakeCoachPrograms implements CoachPrograms {
  final _sends = <String, (String, PendingProgram)>{};
  final _changes = StreamController<void>.broadcast(sync: true);

  PendingProgram? operator [](String id) => _sends[id]?.$2;

  /// Adds or replaces a send in [clientUid]'s account, as the server would.
  void put(String clientUid, PendingProgram p) {
    _sends[p.id] = (clientUid, p);
    _changes.add(null);
  }

  /// The client whose account holds send [id].
  String? clientOf(String id) => _sends[id]?.$1;

  /// Every send in [clientUid]'s account.
  List<PendingProgram> of(String clientUid) => [
    for (final (c, p) in _sends.values)
      if (c == clientUid) p,
  ];

  Stream<T> _watch<T>(T Function() read) {
    late StreamController<T> c;
    StreamSubscription<void>? changes;
    c = StreamController<T>(
      onListen: () {
        c.add(read());
        changes = _changes.stream.listen((_) => c.add(read()));
      },
      onCancel: () => changes?.cancel(),
    );
    return c.stream;
  }

  @override
  Stream<List<PendingProgram>> pendingFor(String clientUid) =>
      _watch(() => [for (final p in of(clientUid)) if (p.status == PendingStatus.pending) p]);

  // Filtered by link, as the rules require of a coach's query (Ruling P19).
  @override
  Stream<PendingProgram?> latestSent(String clientUid, String linkId) => _watch(() {
    PendingProgram? latest;
    for (final p in of(clientUid)) {
      if (p.linkId == linkId && (latest == null || p.sentAt.isAfter(latest.sentAt))) latest = p;
    }
    return latest;
  });
}

class FakeCoachTemplates implements CoachTemplates {
  final _templates = <String, (String, CoachTemplate)>{};
  final _changes = StreamController<void>.broadcast(sync: true);

  CoachTemplate? operator [](String id) => _templates[id]?.$2;

  /// Adds or replaces a template of [coachUid], as the server would.
  void put(String coachUid, CoachTemplate t) {
    _templates[t.id] = (coachUid, t);
    _changes.add(null);
  }

  void remove(String id) {
    if (_templates.remove(id) != null) _changes.add(null);
  }

  int count(String coachUid) => _templates.values.where((e) => e.$1 == coachUid).length;

  @override
  Stream<List<CoachTemplate>> of(String coachUid) {
    List<CoachTemplate> read() => [
      for (final (c, t) in _templates.values)
        if (c == coachUid) t,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    late StreamController<List<CoachTemplate>> c;
    StreamSubscription<void>? changes;
    c = StreamController<List<CoachTemplate>>(
      onListen: () {
        c.add(read());
        changes = _changes.stream.listen((_) => c.add(read()));
      },
      onCancel: () => changes?.cancel(),
    );
    return c.stream;
  }
}
