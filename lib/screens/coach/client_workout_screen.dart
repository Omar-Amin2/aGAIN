import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../models/workout_session.dart';
import '../../services/cloud/client_data.dart';
import '../../services/coach/client_stats.dart';
import '../../services/routine_change_set.dart' show RoutineChangeSet;
import '../../state/client_data_store.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/date_grouping.dart';
import '../../utils/units.dart';
import '../../widgets/glass.dart';
import '../../widgets/route_guard.dart';
import '../../widgets/session/set_labels.dart' show formatRating;
import 'client_workouts_tab.dart' show clientWorkoutName;

/// One of a client's workouts on the coach's phone, live: its day, length
/// and notes, then each exercise in the order it was done with its sets.
class ClientWorkoutScreen extends StatefulWidget {
  const ClientWorkoutScreen({super.key, required this.clientUid, required this.sessionId});

  final String clientUid;
  final String sessionId;

  /// "Warm-up · 40 kg × 10", "Set 1 · 80 kg × 8 @8", "Set 1 · 45 s",
  /// "Set 1 · 2 000 m in 600 s": one set of a card, [number] its place
  /// among the card's normal sets (warm-ups, drops and failures go by
  /// name, as the set table's letters do).
  static String setLine(SetEntry s, int number, ExerciseTracking tracking, WeightUnit unit) {
    final name = s.setType == SetType.normal ? tr('Set {0}', [number]) : s.setType.label;
    final side = s.side;
    final label = side == null ? name : tr('{0}, {1}', [name, side.sideName]);
    final w = s.actualWeight;
    final time = s.durationSeconds ?? 0;
    final distance = s.distanceM ?? 0;
    final String value;
    if (s.actualReps > 0) {
      final load = switch (tracking) {
        ExerciseTracking.weightReps => unit.format(w),
        ExerciseTracking.assisted => '−${unit.format(w)}',
        _ => '+${unit.format(w)}',
      };
      value = w > 0.01 ? '$load × ${s.actualReps}' : plural(s.actualReps, 'rep');
    } else if (distance > 0 && time > 0) {
      value = tr('{0} m in {1} s', [_meters(distance), time]);
    } else if (distance > 0) {
      value = tr('{0} m', [_meters(distance)]);
    } else {
      value = tr('{0} s', [time]);
    }
    final rating = formatRating(s);
    final rated = rating == null ? value : (rating.startsWith('@') ? '$value $rating' : '$value · $rating');
    return '$label · $rated';
  }

  /// 2000 → "2 000".
  static String _meters(double m) =>
      m.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');

  @override
  State<ClientWorkoutScreen> createState() => _ClientWorkoutScreenState();
}

class _ClientWorkoutScreenState extends State<ClientWorkoutScreen> {
  static const _needs = {
    ClientCollection.sessions,
    ClientCollection.sets,
    ClientCollection.routines,
    ClientCollection.exercises,
  };

  late final ClientFeed _feed;

  @override
  void initState() {
    super.initState();
    _feed = context.read<ClientDataStore>().watch(widget.clientUid, _needs)..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _feed
      ..removeListener(_changed)
      ..release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = _feed.state;
    if (state == ClientFeedState.ended) return const ClientLinkEnded();
    final data = _feed.data;
    WorkoutSession? session;
    for (final w in data.sessions) {
      if (w.id == widget.sessionId && !w.isDeleted) session = w;
    }
    if (session == null) {
      return GlassScaffold(
        appBar: AppBar(),
        body: Center(
          child: state == ClientFeedState.loading
              ? const CircularProgressIndicator.adaptive()
              : Text(tr('This workout was deleted.')),
        ),
      );
    }
    return GlassScaffold(
      appBar: AppBar(title: Text(clientWorkoutName(data, session))),
      body: _body(context, data, session),
    );
  }

  Widget _body(BuildContext context, ClientSnapshot data, WorkoutSession w) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.read<LibraryStore>();
    final sets = data.setsBySession[w.id] ?? const <SetEntry>[];
    final byCard = <CardKey, List<SetEntry>>{};
    for (final s in sets) {
      byCard.putIfAbsent(s.card, () => []).add(s);
    }
    final notes = (w.notes ?? '').trim();
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
      children: [
        Text(
          workoutDayTime(w.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context)),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Text(
          w.isFinished ? formatWorkoutLength(w.durationSeconds) : tr('Training now'),
          style: TextStyle(color: p.textSecondary),
        ),
        if (notes.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(notes),
        ],
        const SizedBox(height: AppSpacing.md),
        for (final card in RoutineChangeSet.cardsInGroupOrder(sets))
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
            child: _card(data, card.exerciseId, byCard[card]!, library, unit),
          ),
      ],
    );
  }

  Widget _card(ClientSnapshot data, String exerciseId, List<SetEntry> sets, LibraryStore library, WeightUnit unit) {
    final exercise = data.exercises[exerciseId] ?? library.find(exerciseId);
    final tracking = exercise?.tracking ?? ExerciseTracking.weightReps;
    final ordered = [...sets]..sort((a, b) {
      final n = a.setNumber.compareTo(b.setNumber);
      return n != 0 ? n : (a.side?.index ?? -1).compareTo(b.side?.index ?? -1);
    });
    // A left and right of one set share its number, and count once.
    final numbers = <int, int>{};
    for (final s in ordered) {
      if (s.setType == SetType.normal) numbers.putIfAbsent(s.setNumber, () => numbers.length + 1);
    }
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            ClientStats.exerciseName(data, exerciseId, library.find),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final s in ordered)
            Text(ClientWorkoutScreen.setLine(s, numbers[s.setNumber] ?? 0, tracking, unit)),
        ],
      ),
    );
  }
}
