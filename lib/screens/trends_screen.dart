import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/goal.dart';
import '../services/stats_service.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/pro_gate.dart';
import 'workout_launcher.dart';

/// Screen 9: volume, sessions, PRs, 1RM progression and goals.
/// Charts are intentionally basic in Phase 2.
class TrendsScreen extends StatefulWidget {
  const TrendsScreen({super.key});

  @override
  State<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends State<TrendsScreen> {
  String? _exerciseId;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final now = DateTime.now();

    final sessions = history.sessions;
    final bySession = history.setsBySession;
    final totalVolume = StatsService.totalVolume(history.allSets);
    final prs = StatsService.personalRecords(
      sessions: sessions,
      setsBySession: bySession,
    );
    final weekly = StatsService.weeklyVolume(
      sessions: sessions,
      setsBySession: bySession,
      now: now,
      firstWeekday: context.select<SettingsController, int>((s) => s.weekStart),
    );
    final byGroup = StatsService.volumeByMuscleGroup(
      history.allSets,
      library.byId,
    );

    final trackedIds = prs.records.map((r) => r.exerciseId).toList();
    final selectedId = trackedIds.contains(_exerciseId)
        ? _exerciseId
        : trackedIds.firstOrNull;
    final progression = selectedId == null
        ? const <OneRepMaxPoint>[]
        : StatsService.oneRepMaxProgression(
            exerciseId: selectedId,
            sessions: sessions,
            setsBySession: bySession,
          );

    String vol(double kg) => formatCompact(unit.fromKg(kg));

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        const ScreenHeader(title: 'Trends', subtitle: 'All-time progress'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Only in the last two days of a Pro preview the lifter started.
              const ProPreviewBanner(margin: EdgeInsets.only(bottom: AppSpacing.md)),
              if (sessions.isEmpty)
                EmptyState(
                  icon: Icons.insights_rounded,
                  title: 'Trends need a workout',
                  message:
                      'Log your first session to see weight lifted, personal records and estimated 1RM here.',
                  actionLabel: 'Start freeform workout',
                  onAction: () => startWorkout(context),
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: StatTile(
                        label: '${unit.label} lifted',
                        value: vol(totalVolume),
                        icon: Icons.stacked_bar_chart_rounded,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: StatTile(
                        label: 'Sessions',
                        value: '${sessions.length}',
                        icon: Icons.event_available_rounded,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: StatTile(
                        label: 'PRs set',
                        value: '${prs.prEvents}',
                        icon: Icons.emoji_events_rounded,
                      ),
                    ),
                  ],
                ),
                AdaptiveColumns(
                  minItemWidth: 420,
                  maxColumns: 2,
                  spacing: AppSpacing.xl,
                  runSpacing: 0,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionLabel('Weight lifted per week'),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.cardInset,
                            0,
                            AppSpacing.cardInset,
                            AppSpacing.sm,
                          ),
                          child: Text(
                            'Reps × weight, added up over every set. Last 8 weeks, this week in yellow.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        GlassPanel(
                          child: SimpleBarChart(
                            data: [
                              for (final w in weekly)
                                BarDatum(
                                  DateFormat('d/M').format(w.weekStart),
                                  unit.fromKg(w.volume),
                                  // This week stands out; past weeks stay quiet.
                                  color: w == weekly.last
                                      ? context.palette.accent
                                      : null,
                                ),
                            ],
                            valueLabel: formatCompact,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionLabel('Weight lifted by muscle group'),
                        GlassPanel(
                          child: HorizontalBars(
                            data: [
                              for (final e in byGroup)
                                BarDatum(
                                  e.key,
                                  unit.fromKg(e.value),
                                  color: PlateColors.forMuscle(e.key),
                                ),
                            ],
                            valueLabel: formatCompact,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionLabel('Estimated 1RM progression'),
                        GlassPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                height: 40,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  children: [
                                    for (final id in trackedIds) ...[
                                      GlassChip(
                                        label:
                                            library.find(id)?.name ??
                                            'Exercise',
                                        selected: id == selectedId,
                                        onTap: () =>
                                            setState(() => _exerciseId = id),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: AppSpacing.lg),
                              SparkLine(
                                values: [
                                  for (final pt in progression)
                                    unit.fromKg(pt.value),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              if (progression.isNotEmpty)
                                Text(
                                  'Latest ${unit.format(progression.last.value)} · '
                                  '${progression.length} session${progression.length == 1 ? '' : 's'} (Epley formula)',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionLabel('Personal records'),
                        GlassPanel(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                            vertical: AppSpacing.sm,
                          ),
                          child: Column(
                            children: [
                              for (final r in prs.records.take(8))
                                _PrRow(
                                  name:
                                      library.find(r.exerciseId)?.name ??
                                      'Exercise',
                                  oneRm: unit.format(r.bestOneRepMax),
                                  heaviest: unit.format(r.heaviestWeight),
                                  date: DateFormat.MMMd().format(r.achievedOn),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
              const _GoalsSection(),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrRow extends StatelessWidget {
  const _PrRow({
    required this.name,
    required this.oneRm,
    required this.heaviest,
    required this.date,
  });
  final String name;
  final String oneRm;
  final String heaviest;
  final String date;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(Icons.emoji_events_rounded, size: 18, color: PlateColors.yellow),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Heaviest $heaviest · $date',
                  style: TextStyle(color: p.textTertiary, fontSize: 12),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(oneRm, style: AppType.numeral(20)),
              Text(
                'est. 1RM',
                style: TextStyle(color: p.textTertiary, fontSize: 11),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GoalsSection extends StatelessWidget {
  const _GoalsSection();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final goals = context.watch<GoalStore>().goals;
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final now = DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          'Goals',
          trailing: GestureDetector(
            onTap: () => showGlassSheet<void>(
              context,
              builder: (_) => const _NewGoalForm(),
            ),
            child: Text(
              '+ Add goal',
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (goals.isEmpty)
          GlassPanel(
            child: Row(
              children: [
                Icon(Icons.flag_outlined, color: p.textSecondary),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'Set a 1RM target or a weekly workout count to track it here.',
                    style: TextStyle(color: p.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        for (final g in goals) ...[
          Builder(
            builder: (context) {
              final prog = StatsService.goalProgress(
                goal: g,
                sessions: history.sessions,
                setsBySession: history.setsBySession,
                now: now,
                firstWeekday: context.select<SettingsController, int>((s) => s.weekStart),
              );
              final isOneRm = g.type == GoalType.targetOneRepMax;
              final title = isOneRm
                  ? '${library.find(g.targetExerciseId ?? '')?.name ?? 'Exercise'} 1RM'
                  : 'Workouts this week';
              final progressText = isOneRm
                  ? '${unit.format(prog.current)} / ${unit.format(g.targetValue)}'
                  : '${prog.current.toInt()} / ${g.targetValue.toInt()}';
              return Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: GlassPanel(
                  radius: AppRadii.md,
                  padding: const EdgeInsets.all(AppSpacing.cardInset),
                  onLongPress: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Delete goal?',
                      message: 'Remove "$title"?',
                    );
                    if (ok && context.mounted) {
                      await context.read<GoalStore>().delete(g.id);
                    }
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            prog.achieved
                                ? Icons.verified_rounded
                                : Icons.flag_rounded,
                            size: 18,
                            color: prog.achieved ? p.success : p.accent,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            progressText,
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: prog.fraction,
                          minHeight: 8,
                          backgroundColor: p.glassFill,
                          color: prog.achieved ? p.success : p.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
        if (goals.isNotEmpty)
          Text(
            'Long-press a goal to delete it.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

class _NewGoalForm extends StatefulWidget {
  const _NewGoalForm();

  @override
  State<_NewGoalForm> createState() => _NewGoalFormState();
}

class _NewGoalFormState extends State<_NewGoalForm> {
  final _form = GlobalKey<FormState>();
  final _value = TextEditingController();
  GoalType _type = GoalType.weeklySessionCount;
  String? _exerciseId;
  bool _saving = false;
  String? _error;

  /// Most workouts a week a goal can ask for.
  static const _maxPerWeek = 14;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final unit = context.read<SettingsController>().unit;
    final store = context.read<GoalStore>();
    final nav = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final double target = _type == GoalType.targetOneRepMax
          ? unit.toKg(Validators.parseDouble(_value.text)!)
          : int.parse(_value.text.trim()).toDouble();
      await store.add(type: _type, targetValue: target, exerciseId: _exerciseId);
      nav.pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Couldn\'t save the goal. Try again.';
        });
      }
    }
  }

  String? _validateTarget(String? v) {
    if (v == null || v.trim().isEmpty) return 'Enter a target';
    return _type == GoalType.targetOneRepMax
        ? Validators.optionalPositiveDouble(v, max: 1000)
        // The database refuses 0, so 0.4 must not round down to it.
        : Validators.wholeNumber(v, max: _maxPerWeek);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    // Hidden exercises leave the pickers (one already chosen stays listed).
    final exercises = [
      for (final e in context.watch<LibraryStore>().all)
        if (!e.isArchived || e.id == _exerciseId) e,
    ];
    final isOneRm = _type == GoalType.targetOneRepMax;

    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New goal', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            GlassSegmented<GoalType>(
              values: const [
                GoalType.weeklySessionCount,
                GoalType.targetOneRepMax,
              ],
              selected: _type,
              labelOf: (t) => t == GoalType.weeklySessionCount
                  ? 'Weekly workouts'
                  : 'Target 1RM',
              onChanged: (t) => setState(() => _type = t),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (isOneRm) ...[
              DropdownButtonFormField<String>(
                initialValue: _exerciseId,
                isExpanded: true,
                dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
                decoration: const InputDecoration(labelText: 'Exercise'),
                items: [
                  for (final e in exercises)
                    DropdownMenuItem(value: e.id, child: Text(e.name)),
                ],
                validator: (v) => v == null ? 'Choose an exercise' : null,
                onChanged: (v) => setState(() => _exerciseId = v),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            TextFormField(
              controller: _value,
              keyboardType: TextInputType.numberWithOptions(decimal: isOneRm),
              decoration: InputDecoration(
                labelText: isOneRm
                    ? 'Target 1RM (${unit.label})'
                    : 'Workouts per week',
              ),
              validator: _validateTarget,
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: 'Save goal', loading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
