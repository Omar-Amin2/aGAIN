/// A logged set, as far as its number is concerned.
class NumberedSet {
  const NumberedSet({
    required this.id,
    required this.exerciseId,
    required this.setNumber,
    this.occurrence = 0,
    this.loggedAt,
    this.side,
  });

  final String id;
  final String exerciseId;

  /// Which card of the exercise in the session (the same exercise twice).
  final int occurrence;
  final int setNumber;

  /// Epoch ms; null for sets from before v4.
  final int? loggedAt;

  /// Left or right of a single-side set (any value that tells the two
  /// apart); null for both sides at once. The two sides of one set share
  /// its number.
  final Object? side;
}

/// The numbers to fix when a workout is finished (money.md §3.6 "Set
/// numbers", §3.10).
///
/// Two phones that logged the same workout offline both keep their sets,
/// so an exercise can end up with two "set 2"s. The finishing phone
/// renumbers each exercise card 1..n in the order the sets were logged:
/// by `logged_at`, then the old number, then the id, so every phone that
/// runs this gets the same answer. Sets without `logged_at` (from before
/// v4) keep their relative order, ahead of timed ones.
///
/// Returns the new number of every set whose number changes; writing them
/// through the repository stamps and queues them like any edit. Pass the
/// sets that share one numbering (for example only working sets, if
/// warm-ups are labelled apart).
Map<String, int> renumberSets(Iterable<NumberedSet> sets) {
  final cards = <(String, int), List<NumberedSet>>{};
  for (final s in sets) {
    cards.putIfAbsent((s.exerciseId, s.occurrence), () => []).add(s);
  }
  final changes = <String, int>{};
  for (final card in cards.values) {
    card.sort(_byLoggingOrder);
    for (final (i, s) in card.indexed) {
      if (s.setNumber != i + 1) changes[s.id] = i + 1;
    }
  }
  return changes;
}

int _byLoggingOrder(NumberedSet a, NumberedSet b) {
  final at = a.loggedAt;
  final bt = b.loggedAt;
  if ((at == null) != (bt == null)) return at == null ? -1 : 1;
  if (at != null && bt != null && at != bt) return at.compareTo(bt);
  final byNumber = a.setNumber.compareTo(b.setNumber);
  return byNumber != 0 ? byNumber : a.id.compareTo(b.id);
}

/// The numbers to fix on Finish for a workout whose sets may come from two
/// phones (money.md §3.6, §3.10), as [renumberSets] gives them, with two
/// differences:
/// - **One phone's numbering stays.** A card numbered without a clash (no
///   number used twice, a left and a right of one set apart) is left
///   alone: it is the order the lifter kept the rows in (a warm-up added
///   last still comes first), which logging times don't know.
/// - **Single-side sets stay paired.** In a card with a clash, the entries
///   that share a number are taken apart into sets in logging order (the
///   first left with the first right, and so on), each set gets one number
///   by its first entry's time, and both its sides take it.
///
/// Every phone that runs it on the same sets gets the same answer.
Map<String, int> finishNumbers(Iterable<NumberedSet> sets) {
  final cards = <(String, int), List<NumberedSet>>{};
  for (final s in sets) {
    cards.putIfAbsent((s.exerciseId, s.occurrence), () => []).add(s);
  }
  final changes = <String, int>{};
  for (final card in cards.values) {
    final byNumber = <int, List<NumberedSet>>{};
    for (final s in card) {
      byNumber.putIfAbsent(s.setNumber, () => []).add(s);
    }
    if (!byNumber.values.any(_clashes)) continue;
    // Each logical set: its entries (one per side, or one with no side).
    final logical = <List<NumberedSet>>[];
    for (final group in byNumber.values) {
      final open = <List<NumberedSet>>[];
      for (final s in [...group]..sort(_byLoggingOrder)) {
        final home = s.side == null
            ? null
            : open.where((l) => l.first.side != null && l.every((e) => e.side != s.side)).firstOrNull;
        if (home != null) {
          home.add(s);
        } else {
          final fresh = [s];
          open.add(fresh);
          logical.add(fresh);
        }
      }
    }
    final keys = <String, List<NumberedSet>>{};
    final numbered = [
      for (final l in logical)
        () {
          final first = ([...l]..sort(_byLoggingOrder)).first;
          keys[first.id] = l;
          return NumberedSet(
            id: first.id,
            exerciseId: first.exerciseId,
            occurrence: first.occurrence,
            setNumber: first.setNumber,
            loggedAt: first.loggedAt,
          );
        }(),
    ];
    final moved = renumberSets(numbered);
    for (final MapEntry(key: id, value: l) in keys.entries) {
      final n = moved[id];
      if (n == null) continue;
      for (final e in l) {
        changes[e.id] = n;
      }
    }
  }
  return changes;
}

/// Whether entries sharing one number are more than one set: two with no
/// side, or a sided one beside one without, or one side twice.
bool _clashes(List<NumberedSet> group) {
  if (group.length < 2) return false;
  if (group.any((s) => s.side == null)) return true;
  final sides = <Object?>{};
  for (final s in group) {
    if (!sides.add(s.side)) return true;
  }
  return false;
}
