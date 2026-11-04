import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_link.dart';
import '../../models/coach_program.dart';
import '../../services/cloud/client_data.dart';
import '../../services/cloud/coach_programs.dart';
import '../../services/coach/client_stats.dart';
import '../../state/client_data_store.dart';
import '../../state/coach_streams.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/glass.dart';
import 'send_program_sheet.dart';

/// A client's Plan: the program they are running, what the coach last sent and
/// whether it started, and Send a program (new, or from a template).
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

  CoachLink get _link => widget.client.link;

  @override
  void initState() {
    super.initState();
    widget.feed.addListener(_changed);
    _latest = context.read<CoachPrograms>().latestSent(_link.clientUid, _link.id);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.feed.removeListener(_changed);
    super.dispose();
  }

  void _send() {
    final unit = widget.client.profile?.unit ?? context.read<SettingsController>().unit;
    showSendProgramSheet(
      context,
      SendTarget(linkId: _link.id, clientUid: _link.clientUid, clientName: widget.name, unit: unit),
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
        PrimaryButton(label: tr('Send a program'), icon: Icons.send_rounded, onPressed: _send, wrap: true),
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
