import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_routes.dart';
import '../../data/onboarding_questions.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/barbell.dart';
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
    final hero = MediaQuery.sizeOf(context).height * 0.18;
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
        _Hero(height: hero, index: _index),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          header: true,
          child: Text(tr(_question['title'] as String), style: AppType.title(30, color: p.textPrimary)),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(tr(_question['detail'] as String), style: context.secondaryText),
        const SizedBox(height: AppSpacing.xl),
        if (kind == 'chips')
          _DayChips(options: _options, picked: _picked, onPick: _pick)
        else if (kind == 'grid')
          _OptionGrid(options: _options, picked: _picked, onPick: _pick)
        else
          ..._options.map(
            (o) => Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: OptionCard(
                label: tr(o['label'] as String),
                detail: switch (o['detail']) { final String d => tr(d), _ => null },
                selected: _picked == o['value'],
                onTap: () => _pick(o['value']!),
              ),
            ),
          ),
        if (_holdsForNote) ...[const SizedBox(height: AppSpacing.lg), _Note(tr(kBeginnerRotationNote))],
      ],
    );
  }
}

/// The picture at the top: the loaded bar for question 1, then a symbol of
/// the question.
class _Hero extends StatelessWidget {
  const _Hero({required this.height, required this.index});
  final double height;
  final int index;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (index == 0) return ExcludeSemantics(child: BarbellHero(height: height));
    final icon = index == 1 ? Icons.event_repeat_rounded : Icons.place_outlined;
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Center(
          child: Container(
            width: height,
            height: height,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.glassFill,
              border: Border.all(color: p.glassBorder),
            ),
            child: Icon(icon, size: height * 0.45, color: p.accentText),
          ),
        ),
      ),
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

/// Days a week as choice chips, 48 dp and up.
class _DayChips extends StatelessWidget {
  const _DayChips({required this.options, required this.picked, required this.onPick});
  final List<Map<String, Object>> options;
  final Object? picked;
  final ValueChanged<Object> onPick;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.md,
          children: [
            ...options.map(
              (o) => Semantics(
                inMutuallyExclusiveGroup: true,
                label: tr('{0} days a week', [o['label']]),
                excludeSemantics: true,
                checked: picked == o['value'],
                selected: picked == o['value'],
                enabled: true,
                onTap: () => onPick(o['value']!),
                child: ChoiceChip(
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 40),
                    child: Center(
                      child: Text(
                        o['label'] as String,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  selected: picked == o['value'],
                  onSelected: (_) => onPick(o['value']!),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(tr('days a week'), textAlign: TextAlign.center, style: context.secondaryText),
      ],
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
        const gap = AppSpacing.md;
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
