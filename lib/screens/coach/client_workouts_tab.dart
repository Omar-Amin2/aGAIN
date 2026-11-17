import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/workout_session.dart';
import '../../services/cloud/client_data.dart';
import '../../services/stats/volume_rules.dart' show VolumeRules;
import '../../services/stats_service.dart';
import '../../state/active_session_controller.dart' show ActiveSessionController;
import '../../state/client_data_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/date_grouping.dart';
import '../../utils/units.dart';
import '../../widgets/glass.dart';
import 'client_workout_screen.dart';

/// The name a client's workout goes by on the coach's phone: their routine's
/// name now, else the name it was done under, else "Workout".
String clientWorkoutName(ClientSnapshot s, WorkoutSession w) {
  for (final r in s.routines) {
    if (r.id == w.routineId) return r.name;
  }
  return w.name ?? tr('Workout');
}

/// The workout [s]'s client is doing now: their newest unfinished one, if it
/// started within a workout's longest length
/// ([ActiveSessionController.maxLength], Ruling P23). An older one was left
/// unfinished, not being trained.
WorkoutSession? trainingNow(ClientSnapshot s, DateTime now) {
  for (final w in s.sessions) {
    if (w.isDeleted || w.isFinished) continue;
    return now.difference(w.date) <= ActiveSessionController.maxLength ? w : null;
  }
  return null;
}

/// A client's workouts, live: the one they are doing now ([trainingNow])
/// first, then the rest, newest first, each opening its sets
/// ([ClientWorkoutScreen]).
class ClientWorkoutsTab extends StatelessWidget {
  const ClientWorkoutsTab({super.key, required this.feed});

  final ClientFeed feed;

  @override
  Widget build(BuildContext context) {
    final state = feed.state;
    if (state == ClientFeedState.loading) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final data = feed.data;
    final now = clock.now();
    final live = trainingNow(data, now);
    // Newest first; an unfinished one that isn't [live] is listed as any other.
    final listed = [
      for (final w in data.sessions)
        if (!w.isDeleted && w.id != live?.id) w,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      children: [
        if (live != null) _live(context, live),
        for (final w in listed) _row(context, data, w, now),
        // Offline before anything loaded isn't "no workouts".
        if (live == null && listed.isEmpty && state == ClientFeedState.ready)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: AppSpacing.xl),
            child: Text(tr('No workouts yet'), textAlign: TextAlign.center, style: context.secondaryText),
          ),
      ],
    );
  }

  void _openWorkout(BuildContext context, WorkoutSession w) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ClientWorkoutScreen(clientUid: feed.clientUid, sessionId: w.id)),
  );

  Widget _live(BuildContext context, WorkoutSession w) {
    final p = context.palette;
    final time = clockTime(w.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context));
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
      child: GlassPanel(
        radius: AppRadii.md,
        strong: true,
        padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
        onTap: () => _openWorkout(context, w),
        child: Row(
          children: [
            Icon(Icons.bolt_rounded, color: p.accent),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                tr('Training now · started {0}', [time]),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ClientSnapshot data, WorkoutSession w, DateTime now) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final sets = data.setsBySession[w.id] ?? const [];
    final volume = StatsService.totalVolume(sets, rules: VolumeRules.plain, on: w.date);
    final time = clockTime(w.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context));
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
      child: GlassPanel(
        radius: AppRadii.md,
        padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
        onTap: () => _openWorkout(context, w),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(clientWorkoutName(data, w), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 2),
            Text('${relativeDay(w.date, now: now)} · $time', style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
            Text(
              '${plural(StatsService.setCount(sets), 'set')} · ${formatCompact(unit.fromKg(volume))} ${unit.label}',
              style: TextStyle(color: p.textSecondary, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}
