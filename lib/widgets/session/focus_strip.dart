import '../../state/active_session_controller.dart';

/// The workout's exercises as the overview lists them and the focus view
/// steps through them (tester
/// feedback, 17 Nov): a superset is one step, with all its members, since
/// the dock goes round them; every other exercise is a step of its own.
List<List<SessionExercise>> workoutSteps(ActiveSessionController c) {
  final steps = <List<SessionExercise>>[];
  final seen = <SessionExercise>{};
  for (final e in c.exercises) {
    if (seen.contains(e)) continue;
    final members = c.membersOf(e);
    final step = members.isEmpty ? [e] : members;
    seen.addAll(step);
    steps.add(step);
  }
  return steps;
}
