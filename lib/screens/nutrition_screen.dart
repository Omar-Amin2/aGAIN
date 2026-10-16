import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../db/repositories/profile_repository.dart';
import '../models/body_measurement.dart';
import '../models/user_profile.dart';
import '../services/nutrition_calculator.dart';
import '../state/body_store.dart';
import '../state/nutrition_profile.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../l10n/l10n.dart';

/// Opens Nutrition targets ([AppRoutes.nutrition]). With [onboarding] it is
/// onboarding's last, optional step: Skip and Continue both go on.
Future<void> openNutrition(BuildContext context, {bool onboarding = false}) =>
    Navigator.of(context).pushNamed(AppRoutes.nutrition, arguments: {'onboarding': onboarding});

/// How old a body fat reading may be and still count: an older one may no
/// longer match the body weight it is used with.
const kBodyFatFreshFor = Duration(days: 90);

/// The newest body fat reading from the last [kBodyFatFreshFor]; null
/// without one.
double? recentBodyFat(BodyStore body) {
  final m = body.latest(MeasurementKind.bodyFat);
  if (m == null || clock.now().difference(m.measuredAt) > kBodyFatFreshFor) return null;
  return m.value;
}

/// Nutrition targets (`/nutrition`, owner, 13 Oct): daily calories,
/// protein, carbs and fat, estimated from the body profile and the goal
/// ([NutritionCalculator]).
///
/// Asks sex, birth year, height and weight (filled in from the profile and
/// the latest weigh-in), how active the lifter is and their goal; the
/// targets above the form follow every answer. "Set my own" takes calories
/// and protein by hand. A weight that differs from the latest weigh-in is
/// logged as a new one, so Measures and the targets agree. Says it is an
/// estimate, not medical advice.
class NutritionScreen extends StatefulWidget {
  const NutritionScreen({super.key, this.onboarding = false});

  /// The route's arguments: `{'onboarding': bool?}`.
  factory NutritionScreen.fromArguments(Map<Object?, Object?> args) =>
      NutritionScreen(onboarding: args['onboarding'] as bool? ?? false);

  final bool onboarding;

  @override
  State<NutritionScreen> createState() => _NutritionScreenState();
}

class _NutritionScreenState extends State<NutritionScreen> {
  final _form = GlobalKey<FormState>();
  final _birthYear = TextEditingController();
  final _height = TextEditingController();
  final _weight = TextEditingController();
  final _calories = TextEditingController();
  final _protein = TextEditingController();

  NutritionSex? _sex;
  late ActivityLevel _activity;
  late NutritionGoal _goal;
  bool _custom = false;
  UserProfile _profile = const UserProfile();

  /// The weight as filled in, in kg: logged again only if it was changed.
  double? _weightShownKg;
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final n = context.read<NutritionProfile>();
    _sex = n.sex;
    _activity = n.activity;
    _goal = n.goal;
    if (n.birthYear != null) _birthYear.text = '${n.birthYear}';
    if (n.customCalories != null) _calories.text = '${n.customCalories}';
    if (n.customProteinG != null) _protein.text = '${n.customProteinG}';
    _custom = n.customCalories != null || n.customProteinG != null;
    final unit = context.read<SettingsController>().unit;
    final kg = context.read<BodyStore>().currentWeightKg;
    if (kg != null) {
      _weightShownKg = kg;
      _weight.text = formatNumber(unit.fromKg(kg));
    }
    for (final c in [_birthYear, _height, _weight, _calories, _protein]) {
      c.addListener(_changed);
    }
    _load();
  }

  Future<void> _load() async {
    _profile = await context.read<ProfileRepository>().get();
    if (!mounted) return;
    if (_profile.heightCm != null) _height.text = formatNumber(_profile.heightCm!);
    setState(() => _loaded = true);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    for (final c in [_birthYear, _height, _weight, _calories, _protein]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  /// The targets for the answers as they stand; null while one is missing
  /// or out of range.
  NutritionTargets? _preview(WeightUnit unit) {
    final sex = _sex;
    final year = _int(_birthYear);
    final height = Validators.parseDouble(_height.text);
    final shown = Validators.parseDouble(_weight.text);
    if (sex == null || year == null || height == null || shown == null) return null;
    final age = clock.now().year - year;
    final kg = unit.toKg(shown);
    if (_ageError(_birthYear.text) != null ||
        height < NutritionCalculator.minHeightCm ||
        height > NutritionCalculator.maxHeightCm ||
        kg < NutritionCalculator.minWeightKg ||
        kg > NutritionCalculator.maxWeightKg) {
      return null;
    }
    return NutritionCalculator.targets(
      NutritionInputs(
        sex: sex,
        age: age,
        heightCm: height,
        weightKg: kg,
        activity: _activity,
        goal: _goal,
        bodyFatPercent: recentBodyFat(context.read<BodyStore>()),
      ),
      customCalories: _custom ? _int(_calories) : null,
      customProteinG: _custom ? _int(_protein) : null,
    );
  }

  String? _ageError(String? v) {
    final year = int.tryParse(v?.trim() ?? '');
    if (year == null) return tr('Enter a year, like 1995');
    final age = clock.now().year - year;
    if (age < NutritionCalculator.minAge) {
      return tr('Targets are for {0} and older', [NutritionCalculator.minAge]);
    }
    if (age > NutritionCalculator.maxAge) return tr('Enter a year, like 1995');
    return null;
  }

  String? _rangeError(String? v, double min, double max) {
    final n = Validators.parseDouble(v ?? '');
    if (n == null) return tr('Enter a number');
    if (n < min || n > max) return tr('From {0} to {1}', [formatNumber(min), formatNumber(max)]);
    return null;
  }

  String? _optionalWhole(String? v, int min, int max) {
    final t = v?.trim() ?? '';
    if (t.isEmpty) return null;
    return Validators.wholeNumber(t, min: min, max: max);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_sex == null) {
      showSnack(context, tr('Pick male or female: the estimate differs by it.'));
      return;
    }
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final unit = context.read<SettingsController>().unit;
    final nutrition = context.read<NutritionProfile>();
    final body = context.read<BodyStore>();
    final profiles = context.read<ProfileRepository>();
    final height = Validators.parseDouble(_height.text)!;
    final kg = unit.toKg(Validators.parseDouble(_weight.text)!);
    try {
      if (height != _profile.heightCm) {
        await profiles.save(UserProfile(heightCm: height, weightKg: _profile.weightKg));
      }
      // A changed weight is a weigh-in, so Measures shows the same.
      final before = _weightShownKg;
      if (before == null || (unit.fromKg(before) - unit.fromKg(kg)).abs() >= 0.05) {
        await body.add(kind: MeasurementKind.weight, value: kg, measuredAt: clock.now());
      }
      await nutrition.save(
        sex: _sex!,
        birthYear: _int(_birthYear)!,
        activity: _activity,
        goal: _goal,
        customCalories: _custom ? _int(_calories) : null,
        customProteinG: _custom ? _int(_protein) : null,
      );
    } catch (e) {
      debugPrint('Nutrition targets: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, tr('Couldn\'t save your targets. Try again.'));
      return;
    }
    if (!mounted) return;
    if (!widget.onboarding) showSnack(context, tr('Nutrition targets saved.'));
    Navigator.of(context).pop();
  }

  Future<void> _skip() async {
    await context.read<NutritionProfile>().markOffered();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _turnOff() async {
    await context.read<NutritionProfile>().clear();
    if (!mounted) return;
    showSnack(context, tr('Nutrition targets turned off.'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final setUp = context.select<NutritionProfile, bool>((n) => n.isSetUp);
    final targets = _preview(unit);
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final bodyFat = recentBodyFat(context.read<BodyStore>());

    return PopScope(
      // Back in onboarding is Skip: the step is asked once.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && widget.onboarding) context.read<NutritionProfile>().markOffered();
      },
      child: GlassScaffold(
        appBar: AppBar(
          title: Text(tr('Nutrition targets')),
          actions: [if (widget.onboarding) TextButton(onPressed: _saving ? null : _skip, child: Text(tr('Skip')))],
        ),
        body: Form(
          key: _form,
          // Not a lazy list: every field stays built, so Save validates them
          // all, scrolled off or not.
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // After "Step 4 of 4": says this one is extra, and skippable.
                if (widget.onboarding) ...[
                  Text(
                    tr('Last step, optional'),
                    style: TextStyle(color: context.palette.accentText, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                Text(
                  widget.onboarding
                      ? tr(
                          'Want daily calorie and protein targets? Answer a few questions, or skip: you can set them up later in Measures.',
                        )
                      : tr('Daily calories and macros, estimated from your body and your goal.'),
                  style: context.secondaryText,
                ),
                const SizedBox(height: AppSpacing.md),
                _TargetsPanel(targets: targets, goal: _goal),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr(
                    'An estimate to start from, not medical advice. If your weight doesn\'t move as planned after 2–3 weeks, adjust by 100–200 kcal.',
                  ),
                  style: context.secondaryText,
                ),
                SectionLabel(tr('About you')),
                GlassPanel(
                  contentMaxWidth: kFormMaxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('Sex'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: AppSpacing.xs),
                      _Choices<NutritionSex>(
                        values: NutritionSex.values,
                        selected: _sex,
                        label: (s) => tr(s.label),
                        onSelected: (s) => setState(() => _sex = s),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _birthYear,
                        keyboardType: TextInputType.number,
                        inputFormatters: digits,
                        maxLength: 4,
                        decoration: InputDecoration(labelText: tr('Birth year'), counterText: ''),
                        validator: _ageError,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _height,
                        enabled: _loaded,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: decimal,
                        decoration: InputDecoration(labelText: tr('Height (cm)')),
                        validator: (v) =>
                            _rangeError(v, NutritionCalculator.minHeightCm, NutritionCalculator.maxHeightCm),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _weight,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: decimal,
                        decoration: InputDecoration(
                          labelText: tr('Body weight ({0})', [unit.label]),
                          helperText: tr('A new weight is logged in Measures too.'),
                        ),
                        validator: (v) => _rangeError(
                          v,
                          unit.fromKg(NutritionCalculator.minWeightKg).roundToDouble(),
                          unit.fromKg(NutritionCalculator.maxWeightKg).roundToDouble(),
                        ),
                      ),
                      if (bodyFat != null) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          tr('Using your body fat of {0}% from Measures.', [formatNumber(bodyFat)]),
                          style: context.secondaryText,
                        ),
                      ],
                    ],
                  ),
                ),
                SectionLabel(tr('How active are you?')),
                GlassPanel(
                  contentMaxWidth: kFormMaxWidth,
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: RadioGroup<ActivityLevel>(
                    groupValue: _activity,
                    onChanged: (a) => setState(() => _activity = a ?? _activity),
                    child: Column(
                      children: [
                        for (final a in ActivityLevel.values)
                          RadioListTile<ActivityLevel>(
                            value: a,
                            title: Text(tr(a.label)),
                            subtitle: Text(tr(a.detail)),
                          ),
                      ],
                    ),
                  ),
                ),
                SectionLabel(tr('Your goal')),
                GlassPanel(
                  contentMaxWidth: kFormMaxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Choices<NutritionGoal>(
                        values: NutritionGoal.values,
                        selected: _goal,
                        label: (g) => tr(g.label),
                        onSelected: (g) => setState(() => _goal = g),
                      ),
                      const Divider(height: AppSpacing.xl),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr('Set my own calories and protein')),
                        subtitle: Text(tr('Carbs and fat follow your calories.')),
                        value: _custom,
                        onChanged: (v) => setState(() => _custom = v),
                      ),
                      if (_custom) ...[
                        TextFormField(
                          controller: _calories,
                          keyboardType: TextInputType.number,
                          inputFormatters: digits,
                          decoration: InputDecoration(
                            labelText: tr('Calories (kcal)'),
                            hintText: targets == null ? null : '${targets.maintenanceCalories}',
                          ),
                          validator: (v) => _optionalWhole(v, 800, 8000),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        TextFormField(
                          controller: _protein,
                          keyboardType: TextInputType.number,
                          inputFormatters: digits,
                          decoration: InputDecoration(labelText: tr('Protein (g)')),
                          validator: (v) => _optionalWhole(v, 20, 500),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                PrimaryButton(
                  label: widget.onboarding ? tr('Continue') : tr('Save targets'),
                  loading: _saving,
                  onPressed: _save,
                ),
                // Continue needs every answer: the way on without them, as
                // big as Continue (the bar's Skip is small, and on the left
                // in Arabic).
                if (widget.onboarding) ...[
                  const SizedBox(height: AppSpacing.sm),
                  GlassButton(label: tr('Skip for now'), expand: true, onPressed: _saving ? null : _skip),
                ],
                if (setUp && !widget.onboarding) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Center(
                    child: TextButton(onPressed: _saving ? null : _turnOff, child: Text(tr('Turn off targets'))),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One of [values] as chips that wrap (they stay whole at large text).
class _Choices<T> extends StatelessWidget {
  const _Choices({required this.values, required this.selected, required this.label, required this.onSelected});

  final List<T> values;
  final T? selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: [
      for (final v in values)
        ChoiceChip(label: Text(label(v)), selected: v == selected, onSelected: (_) => onSelected(v)),
    ],
  );
}

/// The calories, large, and the three macros under them; a line asking
/// for the answers while [targets] is null.
class _TargetsPanel extends StatelessWidget {
  const _TargetsPanel({required this.targets, required this.goal});

  final NutritionTargets? targets;
  final NutritionGoal goal;

  @override
  Widget build(BuildContext context) {
    final t = targets;
    if (t == null) {
      return GlassPanel(
        child: Text(tr('Fill in the questions below to see your daily targets.'), style: context.secondaryText),
      );
    }
    return GlassPanel(
      strong: true,
      child: NutritionTargetsSummary(targets: t, goal: goal),
    );
  }
}

/// "2,450 kcal a day" with protein, carbs and fat: the screen's panel and
/// the cards in Measures and Settings.
class NutritionTargetsSummary extends StatelessWidget {
  const NutritionTargetsSummary({super.key, required this.targets, required this.goal});

  final NutritionTargets targets;
  final NutritionGoal goal;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final number = NumberFormat.decimalPattern();
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('{0} · daily', [tr(goal.label)]), style: context.secondaryText),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(number.format(targets.calories), style: AppType.numeral(36, color: p.textPrimary)),
              const SizedBox(width: AppSpacing.xs),
              Text(tr('kcal'), style: TextStyle(color: p.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.sm,
            children: [
              _Macro(label: tr('Protein'), grams: targets.proteinG),
              _Macro(label: tr('Carbs'), grams: targets.carbsG),
              _Macro(label: tr('Fat'), grams: targets.fatG),
            ],
          ),
        ],
      ),
    );
  }
}

class _Macro extends StatelessWidget {
  const _Macro({required this.label, required this.grams});

  final String label;
  final int grams;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('{0} g', [grams]), style: AppType.numeral(22, color: p.textPrimary)),
        Text(label, style: context.secondaryText),
      ],
    );
  }
}

/// Measures' and Settings' card: the targets, or a line offering them.
/// Opens [NutritionScreen]. Height is read from the body profile each time
/// the card is built.
class NutritionTargetsCard extends StatefulWidget {
  const NutritionTargetsCard({super.key});

  @override
  State<NutritionTargetsCard> createState() => _NutritionTargetsCardState();
}

class _NutritionTargetsCardState extends State<NutritionTargetsCard> {
  double? _heightCm;

  @override
  void initState() {
    super.initState();
    _readHeight();
  }

  Future<void> _readHeight() async {
    final profile = await context.read<ProfileRepository>().get();
    if (mounted) setState(() => _heightCm = profile.heightCm);
  }

  Future<void> _open() async {
    await openNutrition(context);
    // The screen may have saved a new height.
    if (mounted) await _readHeight();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final nutrition = context.watch<NutritionProfile>();
    final body = context.watch<BodyStore>();
    final targets = nutrition.targetsFor(
      heightCm: _heightCm,
      weightKg: body.currentWeightKg,
      bodyFatPercent: recentBodyFat(body),
    );
    return Semantics(
      button: true,
      child: GlassPanel(
        onTap: _open,
        child: Row(
          children: [
            Expanded(
              child: targets != null
                  ? NutritionTargetsSummary(targets: targets, goal: nutrition.goal)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Nutrition targets'), style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                          nutrition.isSetUp
                              ? tr('Add your height and weight to see your targets.')
                              : tr('Daily calories and macros from your measurements.'),
                          style: context.secondaryText,
                        ),
                      ],
                    ),
            ),
            ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
          ],
        ),
      ),
    );
  }
}
