/// A logged set, as far as its number is concerned.
class NumberedSet {
  const NumberedSet({
    required this.id,
    required this.exerciseId,
    required this.setNumber,
    this.occurrence = 0,
    this.loggedAt,
  });

  final String id;
  final String exerciseId;

  /// Which card of the exercise in the session (the same exercise twice).
  final int occurrence;
  final int setNumber;

  /// Epoch ms; null for sets from before v4.
  final int? loggedAt;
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
