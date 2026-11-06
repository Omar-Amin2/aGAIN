import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../config/app_info.dart';
import '../../l10n/l10n.dart';
import '../../models/coach_link.dart';
import '../../models/coach_program.dart';
import '../../services/cloud/client_data.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/coach_programs.dart';
import '../../services/coach/client_stats.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/client_data_store.dart';
import '../../state/coach_controller.dart';
import '../../state/coach_send_memory.dart';
import '../../state/coach_streams.dart';
import '../../state/program_draft_store.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart' show InlineError;
import '../../widgets/glass.dart';
import '../../widgets/push_off_line.dart';
import '../program_editor_screen.dart';
import 'import_plan_screen.dart';
import 'send_program_sheet.dart';

/// A client's Plan: the program they are running, what the coach last sent and
/// whether it started, and Send a program (new, from a PDF, or from a
/// template); while a PDF import is being checked, Continue checking it.
class ClientPlanTab extends StatefulWidget {
  const ClientPlanTab({super.key, required this.feed, required this.client, required this.name});

  final ClientFeed feed;
  final ClientSummary client;

  /// The client's name for "Waiting for {0} to start it." and the like.
  final String name;

  @override
  State<ClientPlanTab> createState() => _ClientPlanTabState();
}

class _ClientPlanTabState extends State<ClientPlanTab> {
  late final Stream<PendingProgram?> _latest;
  late final CoachController _controller;
  late final CoachSendMemory _memory;

  // The notify switches: the value just tapped while its call runs (and until
  // the link shows it), and which tap is the newest, so a stale answer
  // can't undo a later tap.
  bool? _workoutsTapped, _prsTapped;
  var _workoutsTap = 0, _prsTap = 0;
  var _workoutsCalls = 0, _prsCalls = 0;
  // The link moved while a call on that switch was out.
  var _workoutsMoved = false, _prsMoved = false;
  CoachApiError? _notifyError;

  CoachLink get _link => widget.client.link;

  @override
  void initState() {
    super.initState();
    widget.feed.addListener(_changed);
    _latest = context.read<CoachPrograms>().latestSent(_link.clientUid, _link.id);
    _controller = CoachController(api: context.read<CoachApi>());
    _memory = context.read<SettingsController>().coachSent..addListener(_changed);
  }

  @override
  void didUpdateWidget(ClientPlanTab old) {
    super.didUpdateWidget(old);
    if (old.feed != widget.feed) {
      old.feed.removeListener(_changed);
      widget.feed.addListener(_changed);
    }
    // The link moved (our write arriving, or the coach on another phone):
    // what it says is the truth again.
    // Not while a call is out: its tap is still the newest word, until the
    // answer comes and re-syncs to the link if it moved meanwhile.
    if (old.client.link.notifyWorkouts != _link.notifyWorkouts) {
      if (_workoutsCalls == 0) {
        _workoutsTapped = null;
      } else {
        _workoutsMoved = true;
      }
    }
    if (old.client.link.notifyPRs != _link.notifyPRs) {
      if (_prsCalls == 0) {
        _prsTapped = null;
      } else {
        _prsMoved = true;
      }
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.feed.removeListener(_changed);
    _memory.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  SendTarget get _target => SendTarget(
    linkId: _link.id,
    clientUid: _link.clientUid,
    clientName: widget.name,
    unit: widget.client.profile?.unit ?? context.read<SettingsController>().unit,
  );

  void _send() => showSendProgramSheet(context, _target);

  /// A PDF import still being checked: the server's answer not yet opened
  /// in the editor (its review), else the days made from it that are still
  /// here (the editor on them). Null when there is none.
  ({String name, ProgramDraft? draft})? _checking(RoutineStore store) {
    if (_memory.pendingImport(_link.id) case final kept?) {
      final name = kept['name'];
      if (name is String) return (name: name, draft: null);
    }
    final made = _memory.importing(_link.id);
    if (made == null) return null;
    final days = [for (final id in made.dayIds) if (store.find(id) != null) id];
    if (days.isEmpty) return null;
    return (
      name: made.name,
      draft: ProgramDraft(
        programId: null,
        name: made.name,
        days: days,
        daysPerWeek: made.daysPerWeek,
        made: days,
        openedAs: '',
        savedAt: clock.now(),
      ),
    );
  }

  void _continue(ProgramDraft? draft) => draft == null
      ? openImportPlan(context, _target)
      : openProgramEditor(context, sendTo: _target, draft: draft);

  Future<void> _notify({bool? workouts, bool? prs}) async {
    final tap = workouts != null ? ++_workoutsTap : ++_prsTap;
    setState(() {
      _notifyError = null;
      if (workouts != null) _workoutsTapped = workouts;
      if (prs != null) _prsTapped = prs;
    });
    if (workouts != null) _workoutsCalls++;
    if (prs != null) _prsCalls++;
    if (workouts != null && _workoutsCalls == 1) _workoutsMoved = false;
    if (prs != null && _prsCalls == 1) _prsMoved = false;
    final result = await _controller.setNotify(_link.id, workouts: workouts, prs: prs);
    if (workouts != null) _workoutsCalls--;
    if (prs != null) _prsCalls--;
    if (!mounted) return;
    // A newer tap on the same switch owns it now.
    if (tap != (workouts != null ? _workoutsTap : _prsTap)) return;
    // On failure the switch goes back to the link's. On success the answer
    // is the truth, shown until the link says something else; but if the link
    // moved while the call was out, it knows more than the answer does.
    final stored = result.stored;
    setState(() {
      if (workouts != null) _workoutsTapped = stored == null || _workoutsMoved ? null : stored.workouts;
      if (prs != null) _prsTapped = stored == null || _prsMoved ? null : stored.prs;
      if (stored == null) _notifyError = result.error ?? CoachApiError.server;
    });
  }

  Widget _notifySwitch(String title, bool value, ValueChanged<bool> onChanged) {
    final p = context.palette;
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        activeTrackColor: p.success,
        title: Text(title),
        value: value,
        onChanged: onChanged,
      ),
    );
  }

  Widget _notifySection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Notify me'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        const SizedBox(height: AppSpacing.sm),
        GlassPanel(
          child: Column(
            children: [
              _notifySwitch(
                tr('When {0} finishes a workout', [widget.name]),
                _workoutsTapped ?? _link.notifyWorkouts,
                (v) => _notify(workouts: v),
              ),
              _notifySwitch(
                tr('When {0} sets a personal record', [widget.name]),
                _prsTapped ?? _link.notifyPRs,
                (v) => _notify(prs: v),
              ),
            ],
          ),
        ),
        if (_notifyError != null) ...[
          const SizedBox(height: AppSpacing.sm),
          InlineError(messageFor(_notifyError!)),
        ],
        const SizedBox(height: AppSpacing.sm),
        PushOffLine(
          text: tr("Notifications are off for {0}, so you won't hear when a client accepts or finishes a workout.", [
            AppInfo.name,
          ]),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final feed = widget.feed;
    final running = ClientStats.currentProgram(feed.data);
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      children: [
        if (running != null)
          _program(context, feed.data, running)
        else if (feed.state == ClientFeedState.loading)
          const Padding(
            padding: EdgeInsetsDirectional.symmetric(vertical: AppSpacing.xl),
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        else
          Text(
            feed.state == ClientFeedState.offline ? tr("You're offline. Connect and try again.") : tr('No program running.'),
            style: TextStyle(color: p.textSecondary),
          ),
        StreamBuilder<PendingProgram?>(
          stream: _latest,
          builder: (context, snap) {
            final line = _sentLine(snap.data);
            if (line == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpacing.md),
              child: Text(line, style: TextStyle(color: p.textSecondary)),
            );
          },
        ),
        const SizedBox(height: AppSpacing.lg),
        if (_checking(context.watch<RoutineStore>()) case final checking?) ...[
          GlassButton(
            label: tr('Continue checking {0}', [checking.name]),
            icon: Icons.picture_as_pdf_rounded,
            expand: true,
            onPressed: () => _continue(checking.draft),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        PrimaryButton(label: tr('Send a program'), icon: Icons.send_rounded, onPressed: _send, wrap: true),
        const SizedBox(height: AppSpacing.xl),
        _notifySection(context),
      ],
    );
  }

  /// Nothing for a send from an earlier link (Ruling P8) or one replaced by a
  /// newer one.
  String? _sentLine(PendingProgram? s) {
    if (s == null || s.sentAt.isBefore(_link.createdAt)) return null;
    return switch (s.status) {
      PendingStatus.pending => tr('Sent {0} on {1}. Waiting for {2} to start it.', [
        s.program.name,
        DateFormat.MMMd().format(s.sentAt),
        widget.name,
      ]),
      PendingStatus.accepted => tr('Started on {0}.', [DateFormat.MMMd().format(s.acceptedAt ?? s.sentAt)]),
      PendingStatus.replaced => null,
    };
  }

  Widget _program(BuildContext context, ClientSnapshot data, ClientProgramView v) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(v.program.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
          Text(
            v.fromCoach ? tr('From you') : tr("{0}'s own", [widget.name]),
            style: TextStyle(color: p.textSecondary, fontSize: 12.5),
          ),
          Text(
            tr('Started {0}', [DateFormat.MMMd().format(v.program.startedAt)]),
            style: TextStyle(color: p.textSecondary, fontSize: 12.5),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final d in v.days)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpacing.xs),
              child: Text(programDayLine(d.name, data.itemsByRoutine[d.id]?.length ?? 0)),
            ),
        ],
      ),
    );
  }
}
