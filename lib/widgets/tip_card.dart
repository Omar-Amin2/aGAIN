import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/settings_controller.dart';
import '../state/tips.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Where a first-time tip shows: the first of [candidates] not seen yet
/// ([Tips.next]), or nothing. [hidden] keeps it out of the way for now
/// (a rest counting down, the rest-alert card) without marking it seen.
class TipSlot extends StatelessWidget {
  const TipSlot({super.key, required this.candidates, this.hidden = false, this.padding = EdgeInsets.zero});

  final List<Tip> candidates;
  final bool hidden;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tips = context.read<SettingsController>().tips;
    return ListenableBuilder(
      listenable: tips,
      builder: (context, _) {
        final tip = hidden ? null : tips.next(candidates);
        final still = MediaQuery.disableAnimationsOf(context);
        return AnimatedSize(
          duration: still ? Duration.zero : const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: tip == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: padding,
                  child: TipCard(key: ValueKey(tip), tip: tip, onDismiss: () => tips.dismiss(tip)),
                ),
        );
      },
    );
  }
}

/// One tip: its icon, its line and "Got it". Read out when it appears.
class TipCard extends StatelessWidget {
  const TipCard({super.key, required this.tip, required this.onDismiss});

  final Tip tip;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassPanel(
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
        child: Row(
          children: [
            Icon(tip.iconIn(Directionality.of(context)), size: 20, color: p.accentText),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Semantics(
                label: tr('Tip: {0}', [tr(tip.textIn(Directionality.of(context)))]),
                excludeSemantics: true,
                child: Text(tr(tip.textIn(Directionality.of(context))), style: TextStyle(color: p.textPrimary, fontSize: 14)),
              ),
            ),
            TextButton(
              onPressed: onDismiss,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(tr('Got it'), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
