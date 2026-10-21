import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_routes.dart';
import '../../data/onboarding_questions.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import 'onboarding_frame.dart';
import '../../l10n/l10n.dart';

/// One onboarding question (`'/onboarding/question'`), drawn from
/// [onboardingQuestions]. Its arguments are `{'index': int, 'answers':
/// Map}` ([onboardingQuestionArguments]), read from the route.
///
/// A tap picks an answer, ticks, and moves on 250 ms later; question 1's
/// "I'm experienced" goes straight to the plan. System back returns to the
/// question before, which still shows its answer (each page keeps its own,
/// and passes the answers so far to the next).
class OnboardingQuestionPage extends StatefulWidget {
  const OnboardingQuestionPage({super.key});

  /// How long a picked answer shows before the next page.
  static const advanceDelay = Duration(milliseconds: 250);

  @override
  State<OnboardingQuestionPage> createState() => _OnboardingQuestionPageState();
}

class _OnboardingQuestionPageState extends State<OnboardingQuestionPage> {
  int _index = 0;
  Map<String, Object> _answers = const {};
  Object? _picked;
  bool _read = false;
  Timer? _advance;

  Map<String, Object> get _question => onboardingQuestions[_index];
  String get _id => _question['id'] as String;
  List<Map<String, Object>> get _options => _question['answers'] as List<Map<String, Object>>;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_read) return;
    _read = true;
    final args = ModalRoute.of(context)!.settings.arguments as Map? ?? const {};
    final index = args['index'];
    _index = index is int && index >= 0 && index < onboardingQuestions.length ? index : 0;
    _answers = {...?(args['answers'] as Map?)?.cast<String, Object>()};
    _picked = _answers[_id];
  }

  @override
  void dispose() {
    _advance?.cancel();
    super.dispose();
  }

  /// A Beginner picking 5 or 6 days reads the rotation note before going on.
  bool get _holdsForNote =>
      _id == OnboardingKeys.days &&
      _answers[OnboardingKeys.level] == 'beginner' &&
      (_picked is int && (_picked as int) >= 5);

  void _pick(Object value) {
    HapticFeedback.selectionClick();
    setState(() => _picked = value);
    _advance?.cancel();
    if (_holdsForNote) return;
    _advance = Timer(OnboardingQuestionPage.advanceDelay, _next);
  }

  void _next() {
    if (!mounted || _picked == null) return;
    // Only from the page on top (not one back has uncovered meanwhile).
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final answers = {..._answers, _id: _picked!};
    final experienced = _id == OnboardingKeys.level && _picked == 'advanced';
    final last = _index + 1 >= onboardingQuestions.length;
    if (experienced || last) {
      Navigator.of(context).pushNamed(AppRoutes.onboardingPlan, arguments: {'answers': answers});
    } else {
      Navigator.of(context).pushNamed(
        AppRoutes.onboardingQuestion,
        arguments: onboardingQuestionArguments(_index + 1, answers),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final kind = _question['kind'];
    return OnboardingFrame(
      step: _index,
      // Skip keeps the answers, this page's too (one tapped inside the
      // advance, or held by the Beginner note).
      onSkip: () {
        _advance?.cancel();
        return skipOnboarding(context, {..._answers, _id: ?_picked});
      },
      bottom: _holdsForNote
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.gutter,
                AppSpacing.sm,
                AppSpacing.gutter,
                AppSpacing.lg,
              ),
              child: PrimaryButton(label: tr('Continue'), onPressed: _next),
            )
          : null,
      children: [
        Semantics(
          header: true,
          child: Text(tr(_question['title'] as String), style: AppType.title(28, color: p.textPrimary)),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(tr(_question['detail'] as String), style: context.secondaryText),
        const SizedBox(height: AppSpacing.lg),
        if (kind == 'chips')
          _DayChips(options: _options, picked: _picked, onPick: _pick)
        else if (kind == 'grid')
          _OptionGrid(options: _options, picked: _picked, onPick: _pick)
        else
          ..._options.map(
            (o) => Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: OptionCard(
                label: tr(o['label'] as String),
                detail: switch (o['detail']) { final String d => tr(d), _ => null },
                selected: _picked == o['value'],
                onTap: () => _pick(o['value']!),
              ),
            ),
          ),
        if (kind == 'chips') ...[
          const SizedBox(height: AppSpacing.lg),
          _Note(tr(_holdsForNote ? kBeginnerRotationNote : kDaysNote)),
        ],
        if (_id == OnboardingKeys.level) ...[
          const SizedBox(height: AppSpacing.md),
          Text(tr(kLevelChangeLater), textAlign: TextAlign.center, style: context.secondaryText),
        ],
      ],
    );
  }
}

/// An answer as a tappable card, at least 72 dp tall, read by a screen
/// reader as one radio button of a group.
class OptionCard extends StatelessWidget {
  const OptionCard({
    super.key,
    required this.label,
    this.detail,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  static const labelStyle = TextStyle(fontWeight: FontWeight.w700, fontSize: 17);

  /// The card's width around its text: padding, the radio and its gap,
  /// and the selected edge.
  static const chromeWidth = AppSpacing.lg * 2 + 24 + AppSpacing.md + 4;

  /// The card's height around its text: padding and the selected edge.
  static const chromeHeight = AppSpacing.md * 2 + 4;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final edge = selected ? p.selectionEdge : p.glassBorder;
    // A radio button of the question's group, as RadioListTile reads.
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      enabled: true,
      label: detail == null ? label : '$label. $detail',
      excludeSemantics: true,
      onTap: onTap,
      child: Card(
        color: selected ? p.glassFillStrong : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: edge, width: selected ? 2 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              child: Row(
                children: [
                  Icon(
                    selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: selected ? p.accentText : p.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: labelStyle),
                        if (detail != null) ...[
                          const SizedBox(height: 2),
                          Text(detail!, style: context.secondaryText),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Days a week as one row of round buttons, 48 dp and up (owner, 21 Oct:
/// not five tall ones): the one picked filled in plate yellow.
class _DayChips extends StatelessWidget {
  const _DayChips({required this.options, required this.picked, required this.onPick});
  final List<Map<String, Object>> options;
  final Object? picked;
  final ValueChanged<Object> onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(builder: (context, c) {
      // Five across whatever the width: from the text's size, but never
      // wider than a fifth of the row (a 320 phone at large text), nor
      // under 48.
      final fits = (c.maxWidth - 4 * AppSpacing.xs) / options.length;
      final size = MediaQuery.textScalerOf(context).scale(56).clamp(56.0, 64.0).clamp(48.0, fits < 48 ? 48.0 : fits);
      return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final o in options)
          Semantics(
            inMutuallyExclusiveGroup: true,
            label: tr('{0} days a week', [o['label']]),
            excludeSemantics: true,
            checked: picked == o['value'],
            selected: picked == o['value'],
            enabled: true,
            button: true,
            onTap: () => onPick(o['value']!),
            child: _DayButton(
              label: o['label'] as String,
              picked: picked == o['value'],
              onTap: () => onPick(o['value']!),
              palette: p,
              size: size,
            ),
          ),
      ],
    );
    });
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({
    required this.label,
    required this.picked,
    required this.onTap,
    required this.palette,
    required this.size,
  });
  final double size;
  final String label;
  final bool picked;
  final VoidCallback onTap;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: picked ? PlateColors.yellow : palette.glassFill,
      shape: CircleBorder(side: BorderSide(color: picked ? PlateColors.yellow : palette.controlBorder, width: 1.5)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Text(
              label,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: picked ? PlateColors.rubber : palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Equipment as option cards in a grid: one column on a phone, three from
/// 600 dp.
class _OptionGrid extends StatelessWidget {
  const _OptionGrid({required this.options, required this.picked, required this.onPick});
  final List<Map<String, Object>> options;
  final Object? picked;
  final ValueChanged<Object> onPick;

  /// The tallest card's height at [width]: a grid's cells are all one
  /// size, so it is measured rather than guessed, and nothing overflows at
  /// 200% text. At least 72 dp.
  double _cardHeight(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    final textWidth = width - OptionCard.chromeWidth;
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout(maxWidth: textWidth);
      final h = painter.height;
      painter.dispose();
      return h;
    }

    var tallest = 0.0;
    for (final o in options) {
      var h = measure(tr(o['label'] as String), OptionCard.labelStyle);
      if (o['detail'] case final String detail) h += 2 + measure(tr(detail), context.secondaryText);
      if (h > tallest) tallest = h;
    }
    final height = tallest + OptionCard.chromeHeight + AppSpacing.sm;
    return height < 72 ? 72 : height;
  }

  @override
  Widget build(BuildContext context) {
    final columns = MediaQuery.sizeOf(context).width >= 600 ? 3 : 1;
    return LayoutBuilder(
      builder: (context, c) {
        const gap = AppSpacing.sm;
        final width = (c.maxWidth - gap * (columns - 1)) / columns;
        final height = _cardHeight(context, width);
        return GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          childAspectRatio: width / height,
          children: [
            ...options.map(
              (o) => OptionCard(
                label: tr(o['label'] as String),
                detail: switch (o['detail']) { final String d => tr(d), _ => null },
                selected: picked == o['value'],
                onTap: () => onPick(o['value']!),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: p.glassBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(Icons.info_outline_rounded, color: p.accentText)),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
