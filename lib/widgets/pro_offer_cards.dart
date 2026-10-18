import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/pricing.dart';
import '../config/pro_features.dart';
import '../services/pro_offers.dart';
import '../services/stats/insights_plus.dart';
import '../services/upsell_policy.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'glass.dart';
import 'glass_sheet.dart';
import 'pro_gate.dart';
import '../l10n/l10n.dart';

/// The moments the app offers Pro by itself ([ProOffers]; decisions.md,
/// "Pro offers"). Each opens the Pro screen with its [ProEntry], so the
/// store counts trial starts per moment. None blurs or locks anything the
/// lifter made: they say what Pro adds, with the lifter's own numbers.

/// The yearly plan's free days, when the store gave this customer a trial
/// and the offers have loaded; null otherwise (then nothing promises one).
int? _trialDays(ProController pro) => pro.offerFor(ProPlan.yearly)?.freeTrialDays;

String _tryLabel(int? days) => days == null ? tr('See Pro') : tr('Try {0} days free', ['$days']);

/// Loads the plans once, quietly, so a card can say whether there is a trial.
void _loadOffersFor(ProController pro, ProEntry entry) {
  if (pro.offersState == OffersState.idle) pro.loadOffers(from: entry);
}

/// On Home: once per install, right after onboarding, a sheet offering
/// Pro with the yearly plan's trial and an obvious "Not now"
/// ([ProEntry.onboarding]). It waits while a workout is open or another
/// screen is over the tabs, and shows on Home only, never in onboarding
/// itself. Draws nothing.
class ProWelcomeOffer extends StatefulWidget {
  const ProWelcomeOffer({super.key});

  @override
  State<ProWelcomeOffer> createState() => _ProWelcomeOfferState();
}

class _ProWelcomeOfferState extends State<ProWelcomeOffer> {
  var _opened = false;

  bool _allowed(BuildContext context) {
    final pro = context.read<ProController>();
    final inWorkout =
        context.read<HistoryStore>().inProgress.isNotEmpty || (context.read<LiveWorkout?>()?.keeping ?? false);
    return TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        pro.proOffers.mayOffer(
          ProEntry.onboarding,
          place: UpsellPlace.home,
          isPro: pro.isPro,
          salesOpen: pro.salesOpen,
          inWorkout: inWorkout,
          onboardedAt: context.read<TrainingProfile>().planChosenAt,
        );
  }

  Future<void> _open() async {
    if (!mounted || !_allowed(context)) {
      _opened = false;
      return;
    }
    final pro = context.read<ProController>();
    await pro.proOffers.recordShown(ProEntry.onboarding, UpsellPlace.home);
    _loadOffersFor(pro, ProEntry.onboarding);
    if (!mounted) return;
    final routines = context.read<RoutineStore>();
    final planned = routines.activeProgram != null || routines.routines.isNotEmpty;
    final see = await showGlassSheet<bool>(
      context,
      animationStyle: MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null,
      builder: (_) => _WelcomeSheet(planned: planned),
    );
    if (see == true && mounted) {
      await ProGate.open(context, from: UpsellPlace.home, source: ProEntry.onboarding);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt when the tabs come back on top, a workout ends or Pro changes.
    context.watch<ProController>();
    context.watch<HistoryStore>();
    context.select<TrainingProfile, DateTime?>((t) => t.planChosenAt);
    if (!_opened && _allowed(context)) {
      _opened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _open());
    }
    return const SizedBox.shrink();
  }
}

class _WelcomeSheet extends StatelessWidget {
  const _WelcomeSheet({required this.planned});

  /// The lifter left onboarding with a plan or routines.
  final bool planned;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pro = context.watch<ProController>();
    final days = _trialDays(pro);
    final yearly = pro.offerFor(ProPlan.yearly);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              planned ? tr('Your plan is ready.') : tr('You\'re all set.'),
              style: AppType.title(26, color: p.textPrimary),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Pro plans your next block for you, shows every chart over all time and tells you when a lift stalls.'),
            style: TextStyle(color: p.textSecondary, fontSize: 16, height: 1.35),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Everything free stays free, for good.'),
            style: TextStyle(color: p.textTertiary, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: _tryLabel(days),
            icon: Icons.workspace_premium_rounded,
            expand: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          if (days != null && yearly != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              tr('{0} days free, then {1} a year. Cancel anytime.', ['$days', yearly.priceString]),
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textSecondary, fontSize: 13),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: AdaptiveTextButton(label: tr('Not now'), onPressed: () => Navigator.of(context).pop(false)),
          ),
        ],
      ),
    );
  }
}

/// Home's one-time card after the [ProOffers.milestoneWorkouts]th workout
/// ([ProEntry.milestone]), when no other nudge has today. `HomeNudges`
/// shows it in the place of its own cards.
class ProMilestoneCard extends StatefulWidget {
  const ProMilestoneCard({super.key, required this.workouts});

  final int workouts;

  /// Whether it may show now ([ProOffers.mayOffer]).
  static bool applies(BuildContext context, {required int workouts}) {
    if (workouts < ProOffers.milestoneWorkouts) return false;
    final pro = context.read<ProController>();
    return pro.proOffers.mayOffer(
      ProEntry.milestone,
      place: UpsellPlace.home,
      isPro: pro.isPro,
      salesOpen: pro.salesOpen,
      inWorkout: context.read<HistoryStore>().inProgress.isNotEmpty,
    );
  }

  @override
  State<ProMilestoneCard> createState() => _ProMilestoneCardState();
}

class _ProMilestoneCardState extends State<ProMilestoneCard> {
  var _dismissed = false;

  @override
  void initState() {
    super.initState();
    _loadOffersFor(context.read<ProController>(), ProEntry.milestone);
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    final pro = context.watch<ProController>();
    return ProOfferShown(
      entry: ProEntry.milestone,
      place: UpsellPlace.home,
      child: _OfferCard(
        icon: Icons.emoji_events_outlined,
        title: tr('{0} workouts in.', ['${widget.workouts}']),
        body: tr('Ready for a plan that progresses on its own? Pro\'s blocks do the planning for you.'),
        action: _tryLabel(_trialDays(pro)),
        onAction: () => ProGate.open(
          context,
          from: UpsellPlace.home,
          feature: ProFeature.periodizedBlocks,
          source: ProEntry.milestone,
        ),
        onDismiss: () async {
          await pro.proOffers.dismiss(ProEntry.milestone);
          if (mounted) setState(() => _dismissed = true);
        },
      ),
    );
  }
}

/// On Trends, for a lifter without Pro: a plateau Insights+ found in their
/// log, said plainly ([ProEntry.plateau]); Pro's alert is what catches it.
/// Nothing when no lift has stalled or the caps say no.
class ProPlateauOffer extends StatefulWidget {
  const ProPlateauOffer({super.key});

  @override
  State<ProPlateauOffer> createState() => _ProPlateauOfferState();
}

class _ProPlateauOfferState extends State<ProPlateauOffer> {
  var _dismissed = false;

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    final pro = context.watch<ProController>();
    final history = context.watch<HistoryStore>();
    if (!pro.proOffers.mayOffer(
      ProEntry.plateau,
      place: UpsellPlace.trends,
      isPro: pro.isPro,
      salesOpen: pro.salesOpen,
      inWorkout: history.inProgress.isNotEmpty,
    )) {
      return const SizedBox.shrink();
    }
    final plateau = InsightsPlus.plateaus(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      now: clock.now(),
    ).firstOrNull;
    if (plateau == null) return const SizedBox.shrink();
    final name = context.read<LibraryStore>().find(plateau.exerciseId)?.displayName ?? tr('Exercise');
    final title = tr('{0} hasn\'t moved in {1}.', [name, plural(plateau.weeks, 'week')]);
    return ProOfferShown(
      entry: ProEntry.plateau,
      place: UpsellPlace.trends,
      child: _OfferCard(
        icon: Icons.trending_flat_rounded,
        title: title,
        body: tr('Pro\'s plateau alerts catch a stall early and say how to get going again.'),
        action: tr('See how'),
        onAction: () => ProGate.open(
          context,
          from: UpsellPlace.trends,
          feature: ProFeature.insightsPlus,
          source: ProEntry.plateau,
          reason: title,
          exerciseId: plateau.exerciseId,
        ),
        onDismiss: () async {
          await pro.proOffers.dismiss(ProEntry.plateau);
          if (mounted) setState(() => _dismissed = true);
        },
      ),
    );
  }
}

/// A Pro offer's card: what it noticed, what Pro does about it, one button
/// and a ×, like Home's nudge cards.
class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
    required this.onDismiss,
  });

  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset,
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.cardInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                const ProBadge(),
                IconButton(
                  tooltip: tr('Not now'),
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                  onPressed: onDismiss,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: Text(body, style: TextStyle(color: p.textSecondary)),
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(label: action, icon: Icons.arrow_forward_rounded, onPressed: onAction),
            ),
          ],
        ),
      ),
    );
  }
}
