import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show IconData, Icons, TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

import '../db/demo_seeder.dart';

/// A first-time tip (owner, 11 Oct: many features follow Hevy's and Strong's
/// places and are easy to miss). Each says one gesture, once, where it is
/// done; Settings › Tips & gestures lists them all.
enum Tip {
  swipeSet(Icons.swipe_left_rounded, 'Swipe a set left to delete it.'),
  // The exercise card's ⋯ or ⋮, as the platform draws it (AppIcons.more, F187).
  cardMenu(null, "An exercise's three-dot menu has supersets, notes, warm-ups and Replace."),
  setType(Icons.looks_one_outlined, "Tap a set's number to make it a warm-up, drop or failure set."),
  previous(Icons.history_rounded, "Tap PREVIOUS to copy last time's set."),
  // The routine card's own ⋯ or ⋮, likewise.
  routineMenu(null,
      "A day's three-dot menu renames, deletes or moves it. Or hold its handle and drag it into another program."),
  pastDay(Icons.event_available_rounded, 'Tap an empty past day to log a past workout.'),
  // Added after the others: the seen list stores tips by name.
  best(Icons.emoji_events_outlined, 'Hold PREVIOUS to see your best at those reps.'),
  pause(Icons.timer_outlined, "Tap the workout's name or timer at the top to pause it or change when you started.");

  const Tip(this._icon, this.text);

  final IconData? _icon;
  final String text;

  IconData get icon => _icon ?? Icons.adaptive.more_rounded;

  /// [icon] and [text] as they read in [direction]: a set swipes toward its
  /// start, so in Arabic it is a swipe to the right (F202). The tip card and
  /// the Tips screen both ask here, so they never disagree.
  IconData iconIn(TextDirection direction) =>
      this == swipeSet && direction == TextDirection.rtl ? Icons.swipe_right_rounded : icon;
  String textIn(TextDirection direction) =>
      this == swipeSet && direction == TextDirection.rtl ? 'Swipe a set right to delete it.' : text;

  /// The workout's, in the order they show (one at a time).
  static const workout = [swipeSet, setType, previous, best, cardMenu, pause];
}

/// Which tips were seen, and Settings' "Show tips" switch.
///
/// Outside `NudgeQueue`'s caps (nothing but critical cards in a workout):
/// the owner asked for these, and they keep their own rules instead. One at
/// a time on a screen ([next]), each once ([dismiss]), never while a rest
/// counts down or the rest-alert card is up (the workout's slot checks), and
/// all of them off with one switch. A demo build starts with them off, so
/// screenshots and the course demo stay clean.
class Tips extends ChangeNotifier {
  Tips(this._prefs);

  final SharedPreferences _prefs;

  static const enabledKey = 'tips.enabled';
  static const seenKey = 'tips.seen';

  bool get enabled => _prefs.getBool(enabledKey) ?? !DemoSeeder.enabled;

  Set<String> get _seen => {...?_prefs.getStringList(seenKey)};

  bool isSeen(Tip tip) => _seen.contains(tip.name);

  /// The first of [candidates] not seen yet, while tips are on.
  Tip? next(Iterable<Tip> candidates) {
    if (!enabled) return null;
    final seen = _seen;
    for (final t in candidates) {
      if (!seen.contains(t.name)) return t;
    }
    return null;
  }

  /// "Got it": [tip] never shows again (until [showAgain]).
  Future<void> dismiss(Tip tip) async {
    await _prefs.setStringList(seenKey, [..._seen, tip.name]);
    notifyListeners();
  }

  Future<void> setEnabled(bool on) async {
    await _prefs.setBool(enabledKey, on);
    notifyListeners();
  }

  /// Every tip again, and the switch on.
  Future<void> showAgain() async {
    await _prefs.remove(seenKey);
    await _prefs.setBool(enabledKey, true);
    notifyListeners();
  }
}
