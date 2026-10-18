import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

/// [template] installed, and for a Pro block every week after the first
/// written too, as Pro writes them one at a time (`BlockWeeks`): the whole
/// program, for tests about all of it.
Future<InstalledProgram> installWhole(
  ProgramInstaller installer,
  RoutineStore store,
  ProgramTemplate template,
  WeightUnit unit, {
  Map<String, double> trainingMaxes = const {},
  DateTime? now,
}) async {
  final installed = await installer.install(template, unit, trainingMaxes: trainingMaxes, now: now);
  for (var week = 1; week < ProPrograms.weeks; week++) {
    await installer.writeWeek(installed.program, template, week, unit, trainingMaxes: trainingMaxes, now: now);
  }
  return InstalledProgram(program: installed.program, days: store.routinesIn(installed.program.id), reused: false);
}
