import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../l10n/l10n.dart';
import '../../models/coach_program.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/coach_links.dart';
import '../../state/account_controller.dart';
import '../../state/client_coach_controller.dart';
import '../../state/history_store.dart';
import '../../state/live_workout.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/shell_tabs.dart';
import '../../state/sync_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/units.dart';
import '../../state/app_tab.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';

/// A program a coach sent, before the client starts it: its name, who sent
/// it, days a week and each day's exercises in the client's unit, with Start
/// this program (Use the new version, for an update) and Not now.
///
/// Starting it waits for a sync (at most 15 s) so the program is on this
/// phone before Home says it is the plan; otherwise Home says it is on its
/// way. Not while a workout runs here: the new version starts with the next.
class CoachProgramScreen extends StatefulWidget {
  const CoachProgramScreen({super.key, required this.id});

  /// The send: `users/{client}/coachPrograms/{id}`.
  final String id;

  static const startKey = ValueKey('coach.program.start');

  @override
  State<CoachProgramScreen> createState() => _CoachProgramScreenState();
}

class _CoachProgramScreenState extends State<CoachProgramScreen> {
  late final ClientCoachController _controller;

  /// The send being started: it leaves the pending list once the server has
  /// it, while the screen still waits for the sync.
  PendingProgram? _starting;

  /// A start refused for a workout the screen didn't see yet.
  var _workoutBlocked = false;

  @override
  void initState() {
    super.initState();
    final history = context.read<HistoryStore>();
    final live = context.read<LiveWorkout?>();
    _controller = ClientCoachController(
      api: context.read<CoachApi>(),
      links: context.read<CoachLinks>(),
      account: context.read<AccountController>(),
      // Nothing here changes the link.
      linkId: () => null,
      workoutInProgress: () => history.inProgress.isNotEmpty || (live?.keeping ?? false),
      syncNow: context.read<SyncController>().syncNow,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _start(PendingProgram send) async {
    // A second tap in the same frame, before the button turns off.
    if (_starting != null) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final routines = context.read<RoutineStore>();
    final shellTabs = context.read<ShellTabs>();
    setState(() => _starting = send);
    final started = await _controller.acceptProgram(send);
    if (!mounted) return;
    if (started == null) {
      setState(() {
        _starting = null;
        // Refused with no error: a workout began since this was drawn (one
        // minimised before it shows in history included).
        _workoutBlocked = _controller.error == null && _controller.workoutInProgress;
      });
      return;
    }
    // So the snack shows on Home whatever tab was open.
    shellTabs.show(AppTab.home);
    nav.popUntil((r) => r.isFirst);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(_startedLine(routines, send, started.accepted, synced: started.synced))));
  }

  /// What Home says once [send] is started: the plan and its first day, or
  /// for an update the routines it changed; on its way when the sync didn't
  /// finish or didn't bring it.
  static String _startedLine(RoutineStore routines, PendingProgram send, AcceptedProgram result,
      {required bool synced}) {
    final program = routines.findProgram(result.programId);
    if (!synced || program == null) return tr("It's on its way. It shows when your phone syncs.");
    if (send.update) {
      final names = {...result.updated, ...result.added}.toList();
      return tr('Coach updated {0}.', [
        switch (names.length) {
          0 => program.name,
          1 => names.single,
          final n => plural(n, 'routine'),
        },
      ]);
    }
    final first = routines.routinesIn(program.id).firstOrNull?.name ?? send.program.days.first.name;
    return tr('{0} is your plan. Up next: {1}.', [program.name, first]);
  }

  void _openNewer(PendingProgram newer) =>
      Navigator.of(context).pushReplacementNamed(AppRoutes.coachProgram, arguments: {'id': newer.id});

  Future<void> _notNow(PendingProgram send) async {
    final nav = Navigator.of(context);
    await context.read<SettingsController>().coachProgramSeen.markSeen(send.id);
    if (mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final all = context.watch<List<PendingProgram>>();
    final pending = all.where((p) => p.id == widget.id).firstOrNull;
    // Newest first: what replaced this one, when it did.
    final newer = all.where((p) => p.id != widget.id).firstOrNull;
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final send = _starting ?? pending;
        final busy = _controller.busy;
        final error = _controller.error;
        final replaced = error == CoachApiError.programReplaced;
        // Instead of Start once this send is replaced or gone.
        final leave = newer != null
            ? PrimaryButton(label: tr('Open the new version'), wrap: true, onPressed: () => _openNewer(newer))
            : PrimaryButton(label: tr('Close'), wrap: true, onPressed: () => Navigator.of(context).maybePop());
        // Until that workout ends.
        final workout = (_workoutBlocked && _controller.workoutInProgress) ||
            history.inProgress.isNotEmpty ||
            (context.read<LiveWorkout?>()?.keeping ?? false);
        return GlassScaffold(
          maxWidth: kFormMaxWidth,
          appBar: AppBar(title: Text(send?.program.name ?? tr('Coach'))),
          bottom: send == null
              ? Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
                  child: leave,
                )
              : Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error != null) ...[InlineError(messageFor(error)), const SizedBox(height: AppSpacing.sm)],
                      if (workout && !busy) ...[
                        Text(
                          tr('Finish your workout first. The new version starts with your next one.'),
                          style: TextStyle(color: context.palette.textSecondary),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      if (replaced)
                        leave
                      else
                        PrimaryButton(
                          key: CoachProgramScreen.startKey,
                          label: send.update ? tr('Use the new version') : tr('Start this program'),
                          loading: busy,
                          wrap: true,
                          onPressed: busy || workout ? null : () => _start(send),
                        ),
                      AdaptiveTextButton(label: tr('Not now'), onPressed: busy ? null : () => _notNow(send)),
                    ],
                  ),
                ),
          body: ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
            children: send == null
                ? [
                    GlassPanel(
                      child: Text(replaced ? messageFor(error!) : tr("This program isn't available any more.")),
                    ),
                  ]
                : _details(context, send, unit),
          ),
        );
      },
    );
  }

  List<Widget> _details(BuildContext context, PendingProgram send, WeightUnit unit) {
    final p = context.palette;
    final perWeek = send.program.daysPerWeek;
    return [
      Text(send.program.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      Text(ClientCoachController.folderFor(send), style: TextStyle(color: p.textSecondary)),
      if (perWeek != null) Text(tr('{0} days a week', [perWeek]), style: TextStyle(color: p.textSecondary)),
      for (final day in send.program.days) ...[
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(day.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              for (final e in day.exercises) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(e.describe(unit), style: TextStyle(color: p.textSecondary)),
              ],
            ],
          ),
        ),
      ],
    ];
  }
}
