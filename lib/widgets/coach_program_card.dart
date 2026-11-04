import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../models/coach_program.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'glass.dart';

/// The newest program a coach sent that waits to be started: "Karim sent you
/// Push Pull Legs" with Open, to its preview ([AppRoutes.coachProgram]).
///
/// On Home ([home]) it hides once that send is put off with Not now on this
/// phone (`CoachProgramSeen`); Settings › Account › Coach shows it until it is
/// started or replaced. Nothing shows without a pending send, which also
/// covers Coach being off (the list is empty then).
class CoachProgramCard extends StatelessWidget {
  const CoachProgramCard({super.key, this.home = false});

  final bool home;

  static const openKey = ValueKey('coach.program.open');

  @override
  Widget build(BuildContext context) {
    final send = context.watch<List<PendingProgram>>().firstOrNull;
    if (send == null) return const SizedBox.shrink();
    final seen = context.read<SettingsController>().coachProgramSeen;
    return ListenableBuilder(
      listenable: seen,
      builder: (context, _) => home && seen.seen(send.id) ? const SizedBox.shrink() : _card(context, send),
    );
  }

  Widget _card(BuildContext context, PendingProgram send) {
    final p = context.palette;
    final coach = send.coachName.trim().isEmpty ? tr('Your coach') : send.coachName.trim();
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.assignment_outlined, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    tr('{0} sent you {1}', [coach, send.program.name]),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                key: openKey,
                label: tr('Open'),
                icon: Icons.visibility_outlined,
                onPressed: () => Navigator.of(context).pushNamed(AppRoutes.coachProgram, arguments: {'id': send.id}),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
