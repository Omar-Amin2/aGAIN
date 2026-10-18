import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/pro_features.dart';
import '../data/starter_programs.dart';
import '../models/experience_level.dart';
import '../services/pro_offers.dart';
import '../services/upsell_policy.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../l10n/l10n.dart';
import '../widgets/pro_gate.dart';

/// What a caller shows over the picker for a tapped plan before taking it
/// (Home's and Routines' preview): true takes it; false or null stays on
/// the list, "Show all" and scroll as they were.
typedef ConfirmPlan = Future<bool> Function(BuildContext context, ProgramTemplate template);

/// Opens the program picker (`'/programs'`) for a lifter at [level] who
/// trains [days] a week with [equipment], and returns the program they
/// tapped, or null when they went back. With [confirm], a tap asks it
/// first, over the list.
Future<ProgramTemplate?> pickProgram(
  BuildContext context, {
  ExperienceLevel? level,
  int? days,
  EquipmentAccess? equipment,
  bool onboarding = false,
  ConfirmPlan? confirm,
}) async {
  // A route from `MaterialApp.routes` returns `dynamic`, so the plan is
  // typed here rather than through `pushNamed<ProgramTemplate>`.
  final picked = await Navigator.of(context).pushNamed(
    AppRoutes.programs,
    arguments: {
      'level': ?level,
      'days': ?days,
      'equipment': ?equipment,
      if (onboarding) 'onboarding': true,
      'confirm': ?confirm,
    },
  );
  return picked is ProgramTemplate ? picked : null;
}

/// The starter programs to choose from (Hevy's Explore › Programs, without
/// the paywall): the ones recommended for the lifter's answers first, then
/// every plan by level behind "Show all". Tapping a plan returns it to the
/// caller ([pickProgram]), which shows or installs it; a caller's [confirm]
/// (the preview) is asked first, over the list, so a Cancel comes back to
/// it. Arguments: `{'level': ExperienceLevel?, 'days': int?, 'equipment':
/// EquipmentAccess?, 'onboarding': bool?, 'confirm': ConfirmPlan?}`; with no
/// level every plan shows at once. From onboarding nothing says Pro
/// (roadmap §5.3).
class ProgramPickerScreen extends StatefulWidget {
  const ProgramPickerScreen({
    super.key,
    this.level,
    this.days,
    this.equipment,
    this.onboarding = false,
    this.confirm,
  });

  /// Opened from onboarding: no "Pro · Free for now" on the advanced plans.
  final bool onboarding;

  final ExperienceLevel? level;
  final int? days;
  final EquipmentAccess? equipment;
  final ConfirmPlan? confirm;

  /// The screen for `'/programs'`' [arguments]: each value is the enum or
  /// its name.
  factory ProgramPickerScreen.fromArguments(Map<Object?, Object?> arguments) {
    final level = arguments['level'];
    final equipment = arguments['equipment'];
    final days = arguments['days'];
    return ProgramPickerScreen(
      level: level is ExperienceLevel ? level : ExperienceLevel.fromName(level),
      days: days is int ? days : null,
      equipment: equipment is EquipmentAccess ? equipment : EquipmentAccess.fromName(equipment),
      onboarding: arguments['onboarding'] == true,
      confirm: arguments['confirm'] as ConfirmPlan?,
    );
  }

  @override
  State<ProgramPickerScreen> createState() => _ProgramPickerScreenState();
}

class _ProgramPickerScreenState extends State<ProgramPickerScreen> {
  late bool _showAll = widget.level == null;

  List<ProgramTemplate> get _recommended {
    final level = widget.level;
    if (level == null) return const [];
    return StarterPrograms.recommend(
      level,
      widget.days ?? 3,
      widget.equipment ?? EquipmentAccess.gym,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Onboarding never shows Pro (roadmap §5.3): once sales open, a free
    // lifter isn't offered the Pro programs there.
    final usable = context.select<ProController, bool>((p) => p.earlyAccessUsable);
    final salesOpen = context.select<ProController, bool>((p) => p.salesOpen);
    bool offered(ProgramTemplate t) =>
        !widget.onboarding || usable || !EarlyAccess.advancedPrograms.contains(t.id);
    final recommended = _recommended.where(offered).toList();
    final rest = [
      for (final t in StarterPrograms.all)
        if (!recommended.contains(t) && offered(t)) t,
    ];
    return GlassScaffold(
      // "Starter plans", as every way here says (Pro's "Plans" are its
      // prices: one word for two things, UX round 2).
      appBar: AppBar(title: Text(tr('Starter plans'))),
      // Eight plans at most: built whole.
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.sm,
          AppSpacing.gutter,
          AppSpacing.xxl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (recommended.isNotEmpty) ...[
              SectionLabel(tr('For you')),
              for (final t in recommended) _PlanTile(template: t, showPro: !widget.onboarding, confirm: widget.confirm),
            ],
            if (!_showAll)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Center(
                  child: AdaptiveTextButton(
                    label: tr('Show all {0} plans', [recommended.length + rest.length]),
                    onPressed: () => setState(() => _showAll = true),
                  ),
                ),
              ),
            if (_showAll) ...[
              for (final level in ExperienceLevel.values) ...[
                if (rest.any((t) => t.level == level)) SectionLabel(level.label),
                for (final t in rest)
                  if (t.level == level) _PlanTile(template: t, showPro: !widget.onboarding, confirm: widget.confirm),
              ],
              // Pro's blocks, once Pro is on sale; never in onboarding.
              if (salesOpen && !widget.onboarding) ...[
                SectionLabel(tr(ProFeature.periodizedBlocks.title)),
                for (final t in StarterPrograms.proOnly) _PlanTile(template: t, showPro: true, confirm: widget.confirm),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// A plan in the list: name, level, place and workouts, its blurb, and its
/// first workout's exercises in two grey lines (Hevy's routine card).
class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.template, required this.showPro, this.confirm});
  final ProgramTemplate template;
  final bool showPro;
  final ConfirmPlan? confirm;

  Future<void> _choose(BuildContext context) async {
    final ask = confirm;
    if (ask != null && !await ask(context, template)) return;
    if (context.mounted) Navigator.of(context).pop(template);
  }

  static String placeLabel(EquipmentAccess e) => e.label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final early = showPro && EarlyAccess.advancedPrograms.contains(template.id);
    // Pro from the start (A2): its PRO badge, and Pro without it.
    final proOnly = showPro && ProPrograms.ids.contains(template.id);
    // Once Pro is on sale, a free lifter sees what a Pro plan is and opens
    // Pro from it; the plans they already started keep running.
    final isPro = context.select<ProController, bool>((p) => p.isPro);
    final locked = (early && !context.select<ProController, bool>((p) => p.earlyAccessUsable)) ||
        (proOnly && !isPro);
    final facts =
        '${template.level.label} · ${placeLabel(template.equipment)} · '
        '${plural(template.days.length, 'workout')}';
    final library = context.read<LibraryStore>();
    final names = [
      for (final i in template.days.first.items) ?library.find(i.exerciseId)?.displayName,
    ].join(listComma);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        onTap: () => locked
            ? ProGate.open(
                context,
                from: UpsellPlace.programs,
                feature: proOnly ? ProFeature.periodizedBlocks : null,
                // Starting a block (ProOffers): the store counts it apart.
                source: proOnly ? ProEntry.block : null,
                reason: proOnly ? tr('{0} plans your next four weeks for you.', [tr(template.name)]) : null,
              )
            : _choose(context),
        child: Semantics(
          button: true,
          label: '${tr(template.name)}. $facts. '
              // As its badge, which a Pro lifter doesn't see (D8).
              '${locked ? tr('Pro. ') : early && !isPro ? tr('Pro, free for now. ') : ''}${tr(template.blurb)}',
          hint: locked ? tr('Opens Pro') : tr('Choose this plan'),
          excludeSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(template.name),
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
                      ),
                      if ((early || proOnly) && !isPro) ...[
                        const SizedBox(height: 4),
                        if (proOnly) const ProBadge() else const EarlyAccessBadge(),
                      ],
                      const SizedBox(height: 2),
                      Text(
                        facts,
                        style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(tr(template.blurb), style: context.secondaryText),
                      if (names.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          names,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.secondaryText,
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
