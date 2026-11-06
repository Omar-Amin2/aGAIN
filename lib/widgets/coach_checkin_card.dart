import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../models/checkin.dart';
import '../screens/coach/ask_checkin_sheet.dart' show checkinPartsLine;
import '../state/checkin_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'glass.dart';

/// The newest check-in a coach asked for that is still open: "Coach Karim
/// wants your check-in", what it asks for, and Open, to the Check-in screen
/// ([AppRoutes.checkin]). On Home under the coach's program card, and in
/// Settings › Account › Coach.
///
/// Nothing shows without an open request, which also covers Coach being off
/// (the list is empty then), nor for one this phone has answered already
/// (the server marks it answered once the check-in syncs).
class CoachCheckinCard extends StatelessWidget {
  const CoachCheckinCard({super.key});

  static const openKey = ValueKey('coach.checkin.open');

  @override
  Widget build(BuildContext context) {
    final checkins = context.watch<CheckinStore>();
    final request = context.watch<List<PendingCheckin>?>()?.where((r) => checkins.forRequest(r.id) == null).firstOrNull;
    if (request == null) return const SizedBox.shrink();
    final p = context.palette;
    final name = request.coachName.trim();
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.fact_check_outlined, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    name.isEmpty ? tr('Your coach wants your check-in') : tr('Coach {0} wants your check-in', [name]),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(checkinPartsLine(request.parts), style: TextStyle(color: p.textSecondary)),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                key: openKey,
                label: tr('Open'),
                icon: Icons.edit_note_rounded,
                onPressed: () => Navigator.of(context).pushNamed(AppRoutes.checkin, arguments: {'requestId': request.id}),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
