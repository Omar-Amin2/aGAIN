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
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/height_field.dart';
import '../widgets/measurement_sheet.dart' show showMeasurementSheet;
import '../widgets/undo_snack.dart';
import '../l10n/l10n.dart';
import 'nutrition_results_screen.dart';
import 'settings_screen.dart' show SettingsGroup, SettingsScreen;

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
/// the latest weigh-in; both in Settings' unit, so feet and inches with lb), how active the lifter is and their goal; the
/// targets above the form follow every answer. "Set my own" takes calories
/// and protein by hand. A weight that differs from the latest weigh-in is
/// logged as a new one, so Measures and the targets agree. Says it is an
/// estimate, not medical advice. Save opens the results
/// ([NutritionResultsScreen]) over the form; in onboarding, Continue goes
/// on to Home, where [NutritionHomeCard] shows them.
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
  final _scroll = ScrollController();
  final _birthYear = TextEditingController();
  final _height = HeightController();
  final _weight = TextEditingController();
  final _calories = TextEditingController();
  final _protein = TextEditingController();

  /// Where Save scrolls when an answer is missing ([_firstProblem]).
  final _stackKey = GlobalKey();
  final _targetsKey = GlobalKey();
  final _statsKey = GlobalKey();
  final _sexKey = GlobalKey();
  final _yearKey = GlobalKey();
  final _heightKey = GlobalKey();
  final _weightKey = GlobalKey();

  NutritionSex? _sex;
  late ActivityLevel _activity;
  late NutritionGoal _goal;
  bool _custom = false;
  UserProfile _profile = const UserProfile();

  /// The weight as filled in, in kg: logged again only if it was changed.
  double? _weightShownKg;
  double? _onboardingBodyFat;
  bool _loaded = false;
  bool _saving = false;
  final _showStickyStrip = ValueNotifier<bool>(false);
  double? _stickyThreshold;
  bool _measureScheduled = false;

  /// Once a Save failed: the Sex chips say so while none is picked, and
  /// each field's error goes as it is fixed.
  bool _tried = false;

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
    final unit = context.read<SettingsController>().bodyWeightUnit;
    final body = context.read<BodyStore>();
    final kg = body.currentWeightKg;
    if (kg != null) {
      _weightShownKg = kg;
      _weight.text = formatNumber(unit.fromKg(kg));
    }
    if (widget.onboarding) _onboardingBodyFat = recentBodyFat(body);
    for (final c in [_birthYear, _height, _weight, _calories, _protein]) {
      c.addListener(_changed);
    }
    _scroll.addListener(_updateStickyStrip);
    _load();
  }

  Future<void> _load() async {
    _profile = await context.read<ProfileRepository>().get();
    if (!mounted) return;
    if (widget.onboarding) _height.fill(_profile.heightCm);
    setState(() => _loaded = true);
  }

  void _changed() => setState(() {});

  void _scheduleStickyMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measureStickyThreshold();
    });
  }

  void _measureStickyThreshold() {
    final targetBox = _targetsKey.currentContext?.findRenderObject() as RenderBox?;
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (targetBox == null || !targetBox.attached || stackBox == null || !stackBox.attached) return;
    if (!_scroll.hasClients) return;
    final bottomY = targetBox.localToGlobal(Offset(0, targetBox.size.height), ancestor: stackBox).dy;
    _stickyThreshold = _scroll.offset + bottomY;
    final next = bottomY <= 0;
    if (next != _showStickyStrip.value) _showStickyStrip.value = next;
  }

  void _updateStickyStrip() {
    final threshold = _stickyThreshold;
    if (threshold == null || !_scroll.hasClients) return;
    final next = _scroll.offset >= threshold;
    if (next != _showStickyStrip.value) _showStickyStrip.value = next;
  }

  @override
  void dispose() {
    _scroll.removeListener(_updateStickyStrip);
    _scroll.dispose();
    _showStickyStrip.dispose();
    for (final c in [_birthYear, _height, _weight, _calories, _protein]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  bool _bodyStatsValid({
    required NutritionSex? sex,
    required int? birthYear,
    required double? heightCm,
    required double? weightKg,
  }) {
    if (sex == null || birthYear == null || heightCm == null || weightKg == null) return false;
    final age = clock.now().year - birthYear;
    return age >= NutritionCalculator.minAge &&
        age <= NutritionCalculator.maxAge &&
        heightCm >= NutritionCalculator.minHeightCm &&
        heightCm <= NutritionCalculator.maxHeightCm &&
        weightKg >= NutritionCalculator.minWeightKg &&
        weightKg <= NutritionCalculator.maxWeightKg;
  }

  /// The targets for the answers as they stand; null while one is missing
  /// or out of range.
  NutritionTargets? _preview({
    required NutritionSex? sex,
    required int? birthYear,
    required double? heightCm,
    required double? weightKg,
    required double? bodyFat,
  }) {
    if (!_bodyStatsValid(sex: sex, birthYear: birthYear, heightCm: heightCm, weightKg: weightKg)) {
      return null;
    }
    return NutritionCalculator.targets(
      NutritionInputs(
        sex: sex!,
        age: clock.now().year - birthYear!,
        heightCm: heightCm!,
        weightKg: weightKg!,
        activity: _activity,
        goal: _goal,
        bodyFatPercent: bodyFat,
      ),
      customCalories: _custom ? _int(_calories) : null,
      customProteinG: _custom ? _int(_protein) : null,
    );
  }

  Future<void> _editInAccount() async {
    await SettingsScreen.openGroup(context, SettingsGroup.account);
    if (mounted) await _load();
  }

  Future<void> _logWeight() async {
    await showMeasurementSheet(context, kind: MeasurementKind.weight);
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

  String? _heightError(LengthUnit unit) {
    final (:cm, :error) = _height.read(unit);
    if (error != null) return error;
    if (cm == null) return tr('Enter a number');
    const min = NutritionCalculator.minHeightCm, max = NutritionCalculator.maxHeightCm;
    if (cm < min || cm > max) {
      return tr('From {0} to {1}', [HeightController.limit(min, unit, up: true), HeightController.limit(max, unit, up: false)]);
    }
    return null;
  }

  String? _weightError(String? v, WeightUnit unit) => _rangeError(
        v,
        unit.fromKg(NutritionCalculator.minWeightKg).roundToDouble(),
        unit.fromKg(NutritionCalculator.maxWeightKg).roundToDouble(),
      );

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

  /// The first answer Save can't take, top to bottom: where it is and what
  /// the snackbar says. One fixed sentence each, never one built from parts:
  /// Arabic orders and joins them differently. Null when only the hand-set
  /// calories or protein are off, which sit just above the button.
  (GlobalKey, String)? _firstProblem(WeightUnit weightUnit, LengthUnit heightUnit) {
    if (_sex == null) return (_sexKey, tr('Pick male or female: the estimate differs by it.'));
    if (_ageError(_birthYear.text) != null) {
      return (_yearKey, _birthYear.text.trim().isEmpty ? tr('Add your birth year.') : tr('Check your birth year.'));
    }
    if (_heightError(heightUnit) != null) {
      return (_heightKey, _height.isEmpty(heightUnit) ? tr('Add your height.') : tr('Check your height.'));
    }
    if (_weightError(_weight.text, weightUnit) != null) {
      return (_weightKey, _weight.text.trim().isEmpty ? tr('Add your weight.') : tr('Check your weight.'));
    }
    return null;
  }

  /// Scrolls [key]'s answer into view, as the routine builder's Save does
  /// (decisions.md, ux.md: name the problem, then show it), at once under
  /// reduced motion. Focus stays put: the number pad (and iOS's bar over
  /// it) would cover the other errors and the snackbar.
  void _reveal(GlobalKey key) {
    final target = key.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.1,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final weightUnit = context.read<SettingsController>().bodyWeightUnit;
    final heightUnit = context.read<SettingsController>().heightUnit;
    final nutrition = context.read<NutritionProfile>();
    final body = context.read<BodyStore>();
    final profiles = context.read<ProfileRepository>();

    final fieldsOk = _form.currentState!.validate();
    final NutritionSex sex;
    final int birthYear;
    final double height;
    final double kg;

    if (widget.onboarding) {
      // Every error shows at once, not one per press; the first is named and
      // scrolled to, since the fields sit a screen above the button.
      if (_sex == null || !fieldsOk) {
        setState(() => _tried = true);
        final problem = _firstProblem(weightUnit, heightUnit);
        if (problem != null) {
          showSnack(context, problem.$2);
          _reveal(problem.$1);
        }
        return;
      }
      sex = _sex!;
      birthYear = _int(_birthYear)!;
      height = _height.read(heightUnit).cm!;
      kg = weightUnit.toKg(Validators.parseDouble(_weight.text)!);
    } else {
      final syncedSex = nutrition.sex;
      final syncedYear = nutrition.birthYear;
      final syncedHeight = _profile.heightCm;
      final syncedWeight = body.currentWeightKg;
      final error = _syncedStatsError(
        sex: syncedSex,
        birthYear: syncedYear,
        heightCm: syncedHeight,
        weightKg: syncedWeight,
      );
      if (error != null) {
        setState(() => _tried = true);
        showSnack(context, error);
        _reveal(_statsKey);
        return;
      }
      if (!fieldsOk) {
        setState(() => _tried = true);
        return;
      }
      sex = syncedSex!;
      birthYear = syncedYear!;
      height = syncedHeight!;
      kg = syncedWeight!;
    }

    setState(() => _saving = true);
    try {
      if (widget.onboarding && height != _profile.heightCm) {
        await profiles.save(UserProfile(heightCm: height, weightKg: _profile.weightKg));
      }
      if (widget.onboarding) {
        // A changed weight is a weigh-in, so Measures shows the same.
        final before = _weightShownKg;
        if (before == null || (weightUnit.fromKg(before) - weightUnit.fromKg(kg)).abs() >= 0.05) {
          await body.add(kind: MeasurementKind.weight, value: kg, measuredAt: clock.now());
        }
      }
      await nutrition.save(
        sex: sex,
        birthYear: birthYear,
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
    final targets = widget.onboarding
        ? null
        : nutrition.targetsFor(heightCm: height, weightKg: kg, bodyFatPercent: recentBodyFat(body));
    // Onboarding's Continue goes on to Home, whose card shows them.
    if (targets == null) {
      Navigator.of(context).pop();
      return;
    }
    // The results, over the form (owner, 18 Oct): Done closes both, Edit
    // details or Back comes back to the answers as they were.
    final done = await showNutritionResults(
      context,
      targets: targets,
      inputs: NutritionInputs(
        sex: nutrition.sex!,
        age: nutrition.age!.clamp(NutritionCalculator.minAge, NutritionCalculator.maxAge),
        heightCm: height,
        weightKg: kg,
        activity: nutrition.activity,
        goal: nutrition.goal,
        bodyFatPercent: recentBodyFat(body),
      ),
      customCalories: nutrition.customCalories != null,
      customProtein: nutrition.customProteinG != null,
    );
    if (!mounted) return;
    if (done ?? false) {
      Navigator.of(context).pop();
      return;
    }
    // Saved: the next Save takes the weight now logged as the shown one.
    setState(() {
      _saving = false;
      _weightShownKg = kg;
      _profile = UserProfile(heightCm: height, weightKg: _profile.weightKg);
    });
  }

  String? _syncedStatsError({
    required NutritionSex? sex,
    required int? birthYear,
    required double? heightCm,
    required double? weightKg,
  }) {
    final staticValid = sex != null &&
        birthYear != null &&
        heightCm != null &&
        _bodyStatsValid(
          sex: sex,
          birthYear: birthYear,
          heightCm: heightCm,
          weightKg: NutritionCalculator.minWeightKg,
        );
    if (!staticValid) return tr('Add your height, sex, and birth year in Account.');
    if (weightKg == null ||
        weightKg < NutritionCalculator.minWeightKg ||
        weightKg > NutritionCalculator.maxWeightKg) {
      return tr('Log your body weight to see your targets.');
    }
    return null;
  }

  Future<void> _skip() async {
    await context.read<NutritionProfile>().markOffered();
    if (mounted) Navigator.of(context).pop();
  }

  /// "Turn off targets", with the app's Undo (UX round 1: "an undo for
  /// removing anything"), which puts every answer back as it was.
  Future<void> _turnOff() async {
    final nutrition = context.read<NutritionProfile>();
    // A second tap while the first runs would snapshot nothing and pop twice.
    if (_saving || !nutrition.isSetUp) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final (sex, year, activity, goal, calories, protein) = (
      nutrition.sex!,
      nutrition.birthYear!,
      nutrition.activity,
      nutrition.goal,
      nutrition.customCalories,
      nutrition.customProteinG,
    );
    await nutrition.clear();
    if (!mounted) return;
    showUndoSnack(
      messenger,
      tr('Nutrition targets turned off.'),
      undo: () async {
        // Targets set up since win.
        if (nutrition.isSetUp) return;
        await nutrition.save(
          sex: sex,
          birthYear: year,
          activity: activity,
          goal: goal,
          customCalories: calories,
          customProteinG: protein,
        );
      },
      failed: tr('Couldn\'t save your targets. Try again.'),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final (weightUnit, heightUnit) = context.select<SettingsController, (WeightUnit, LengthUnit)>(
      (s) => (s.bodyWeightUnit, s.heightUnit),
    );
    final (setUp, syncedSex, syncedYear) = widget.onboarding
        ? (false, null, null)
        : context.select<NutritionProfile, (bool, NutritionSex?, int?)>((n) => (n.isSetUp, n.sex, n.birthYear));
    final (syncedWeight, bodyFat) = widget.onboarding
        ? (null, _onboardingBodyFat)
        : context.select<BodyStore, (double?, double?)>((b) => (b.currentWeightKg, recentBodyFat(b)));
    final shownWeight = widget.onboarding ? Validators.parseDouble(_weight.text) : null;
    final targets = _preview(
      sex: widget.onboarding ? _sex : syncedSex,
      birthYear: widget.onboarding ? _int(_birthYear) : syncedYear,
      heightCm: widget.onboarding ? _height.read(heightUnit).cm : _profile.heightCm,
      weightKg: widget.onboarding ? (shownWeight == null ? null : weightUnit.toKg(shownWeight)) : syncedWeight,
      bodyFat: bodyFat,
    );
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final syncedError = widget.onboarding
        ? null
        : _syncedStatsError(
            sex: syncedSex,
            birthYear: syncedYear,
            heightCm: _profile.heightCm,
            weightKg: syncedWeight,
          );
    _scheduleStickyMeasure();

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
        body: Stack(
          key: _stackKey,
          children: [
            Form(
              key: _form,
              autovalidateMode: _tried ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
              // Not a lazy list: every field stays built, so Save validates them
              // all, scrolled off or not.
              child: SingleChildScrollView(
                controller: _scroll,
                padding: EdgeInsetsDirectional.fromSTEB(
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
                    _TargetsPanel(key: _targetsKey, targets: targets, goal: _goal),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      tr(
                        'An estimate to start from, not medical advice. If your weight doesn\'t move as planned after 2–3 weeks, adjust by 100–200 kcal.',
                      ),
                      style: context.secondaryText,
                    ),
                    SectionLabel(tr('About you')),
                    if (widget.onboarding)
                      GlassPanel(
                        contentMaxWidth: kFormMaxWidth,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Column(
                              key: _sexKey,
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
                                // Chips show no error of their own.
                                if (_tried && _sex == null) ...[
                                  const SizedBox(height: AppSpacing.xs),
                                  InlineError(tr('Pick one')),
                                ],
                              ],
                            ),
                            const SizedBox(height: AppSpacing.md),
                            TextFormField(
                              key: _yearKey,
                              controller: _birthYear,
                              keyboardType: TextInputType.number,
                              inputFormatters: digits,
                              maxLength: 4,
                              decoration: InputDecoration(labelText: tr('Birth year'), counterText: ''),
                              validator: _ageError,
                            ),
                            const SizedBox(height: AppSpacing.md),
                            HeightField(
                              key: _heightKey,
                              controller: _height,
                              unit: heightUnit,
                              enabled: _loaded,
                              validator: () => _heightError(heightUnit),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            TextFormField(
                              key: _weightKey,
                              controller: _weight,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              inputFormatters: decimal,
                              decoration: InputDecoration(
                                labelText: tr('Body weight ({0})', [weightUnit.label]),
                                helperText: tr('A new weight is logged in Measures too.'),
                              ),
                              validator: (v) => _weightError(v, weightUnit),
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
                      )
                    else
                      _SyncedBodyStatsBanner(
                        key: _statsKey,
                        heightCm: _profile.heightCm,
                        weightKg: syncedWeight,
                        sex: syncedSex,
                        birthYear: syncedYear,
                        weightUnit: weightUnit,
                        heightUnit: heightUnit,
                        bodyFat: bodyFat,
                        errorText: _tried ? syncedError : null,
                        onEditAccount: _editInAccount,
                        onLogWeight: _logWeight,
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
                    // Onboarding's way past a step the lifter doesn't want, beside
                    // the header's Skip (every page has one there).
                    if (widget.onboarding) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Center(child: AdaptiveTextButton(label: tr('Skip for now'), onPressed: _saving ? null : _skip)),
                    ] else if (setUp) ...[
                      const SizedBox(height: AppSpacing.lg),
                      Center(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            foregroundColor: context.palette.dangerText,
                          ),
                          onPressed: _saving ? null : _turnOff,
                          child: Text(tr('Turn off targets')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (targets != null)
              PositionedDirectional(
                top: 0,
                start: 0,
                end: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _showStickyStrip,
                  builder: (_, show, child) => show ? child! : const SizedBox.shrink(),
                  child: RepaintBoundary(child: _StickyMacroStrip(targets: targets)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Synced Body stats banner shown on [NutritionScreen] when not in onboarding,
/// linking static personal details to Settings › Account and weight to Measures.
class _SyncedBodyStatsBanner extends StatelessWidget {
  const _SyncedBodyStatsBanner({
    super.key,
    required this.heightCm,
    required this.weightKg,
    required this.sex,
    required this.birthYear,
    required this.weightUnit,
    required this.heightUnit,
    required this.bodyFat,
    required this.errorText,
    required this.onEditAccount,
    required this.onLogWeight,
  });

  final double? heightCm;
  final double? weightKg;
  final NutritionSex? sex;
  final int? birthYear;
  final WeightUnit weightUnit;
  final LengthUnit heightUnit;
  final double? bodyFat;
  final String? errorText;
  final VoidCallback onEditAccount;
  final VoidCallback onLogWeight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final parts = <String>[
      if (weightKg != null) MeasurementKind.weight.format(weightKg!, weightUnit),
      if (heightCm != null) formatHeight(heightCm!, heightUnit),
      if (sex != null) tr(sex!.label),
      if (birthYear != null) tr('{0} yrs', [(clock.now().year - birthYear!).clamp(0, 150)]),
    ];
    final title = Text(tr('Body stats'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5));
    final edit = AdaptiveTextButton(label: tr('Edit in Account'), onPressed: onEditAccount);
    return GlassPanel(
      contentMaxWidth: kFormMaxWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isLargeText(context))
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, edit],
            )
          else
            Row(
              children: [
                Expanded(child: title),
                edit,
              ],
            ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            parts.isEmpty ? tr('No body stats yet.') : parts.join(' · '),
            style: parts.isEmpty
                ? context.secondaryText
                : TextStyle(color: p.textPrimary, fontWeight: FontWeight.w500, fontSize: 15),
          ),
          if (weightKg == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdaptiveTextButton(label: tr('Log weight'), onPressed: onLogWeight),
            ),
          if (bodyFat != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              tr('Using your body fat of {0}% from Measures.', [formatNumber(bodyFat!)]),
              style: context.secondaryText,
            ),
          ],
          if (errorText != null) ...[
            const SizedBox(height: AppSpacing.xs),
            InlineError(errorText!),
          ],
        ],
      ),
    );
  }
}

/// Sticky 48 px frosted strip pinned below the AppBar when [_TargetsPanel]
/// scrolls off-screen, keeping live macro previews visible while adjusting
/// activity and goal controls.
class _StickyMacroStrip extends StatelessWidget {
  const _StickyMacroStrip({required this.targets});

  final NutritionTargets targets;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final number = NumberFormat.decimalPattern();
    final solid = MediaQuery.highContrastOf(context);
    final fill = solid ? Color.alphaBlend(p.glassFillStrong, p.base) : p.glassFillStrong;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Container(
        decoration: BoxDecoration(
          color: fill,
          border: BorderDirectional(bottom: BorderSide(color: p.glassBorder)),
        ),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
        alignment: Alignment.center,
        child: Text(
          tr('{0} kcal · {1}g P · {2}g C · {3}g F', [
            number.format(targets.calories),
            targets.proteinG,
            targets.carbsG,
            targets.fatG,
          ]),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: p.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 14.5,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    if (solid) return Semantics(container: true, child: content);
    return Semantics(
      container: true,
      child: ClipRect(
        child: BackdropFilter.grouped(filter: glassFilter(), child: content),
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
  const _TargetsPanel({super.key, required this.targets, required this.goal});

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

/// "2,450 kcal a day" with protein, carbs and fat: the screen's panel, the
/// results after Save and Measures' card.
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

/// Measures' card (Settings has its own row): the targets, or, until they
/// are set up, a one-line row offering them, so a lifter who doesn't track
/// food isn't given a card over their history. Opens [NutritionScreen].
/// Height is read from the body profile each time the card is built.
class NutritionTargetsCard extends StatefulWidget {
  const NutritionTargetsCard({super.key});

  @override
  State<NutritionTargetsCard> createState() => _NutritionTargetsCardState();
}

/// The targets' cards' height, read from the body profile at first, again
/// after [_open], and whenever the targets are saved: Nutrition targets
/// may have saved a new one, from Home's tab, Measures or Settings.
mixin _TargetsCardHeight<T extends StatefulWidget> on State<T> {
  double? _heightCm;
  late final NutritionProfile _nutrition;

  @override
  void initState() {
    super.initState();
    _nutrition = context.read<NutritionProfile>()..addListener(_readHeight);
    _readHeight();
  }

  @override
  void dispose() {
    _nutrition.removeListener(_readHeight);
    super.dispose();
  }

  Future<void> _readHeight() async {
    final profile = await context.read<ProfileRepository>().get();
    if (mounted) setState(() => _heightCm = profile.heightCm);
  }

  Future<void> _open() async {
    await openNutrition(context);
    if (mounted) await _readHeight();
  }

  /// The targets now; null until set up, or without a height or a weight.
  NutritionTargets? _targets(NutritionProfile nutrition, BodyStore body) => nutrition.targetsFor(
        heightCm: _heightCm,
        weightKg: body.currentWeightKg,
        bodyFatPercent: recentBodyFat(body),
      );
}

class _NutritionTargetsCardState extends State<NutritionTargetsCard> with _TargetsCardHeight {
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final nutrition = context.watch<NutritionProfile>();
    final chevron = ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary));
    if (!nutrition.isSetUp) {
      // Never set up, or turned off: Settings' row, in a slim panel.
      return Semantics(
        button: true,
        child: GlassPanel(
          onTap: _open,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset, vertical: AppSpacing.xs),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(tr('Nutrition targets'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(tr('Not set up'), style: context.secondaryText),
                    ],
                  ),
                ),
                chevron,
              ],
            ),
          ),
        ),
      );
    }
    final targets = _targets(nutrition, context.watch<BodyStore>());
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
                        Text(tr('Add your height and weight to see your targets.'), style: context.secondaryText),
                      ],
                    ),
            ),
            chevron,
          ],
        ),
      ),
    );
  }
}

/// Home's card (owner, 18 Oct): the day's calories and macros on one slim
/// panel, so they stay in sight after Save. Opens [NutritionScreen]. Shown
/// only with targets to show: none set up (Home's one-time nudge and
/// Measures offer them) or no height or weight, and it isn't there.
class NutritionHomeCard extends StatefulWidget {
  const NutritionHomeCard({super.key, this.top = 0});

  /// The space above the card, gone with it.
  final double top;

  @override
  State<NutritionHomeCard> createState() => _NutritionHomeCardState();
}

class _NutritionHomeCardState extends State<NutritionHomeCard> with _TargetsCardHeight {
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final targets = _targets(context.watch<NutritionProfile>(), context.watch<BodyStore>());
    if (targets == null) return const SizedBox.shrink();
    final number = NumberFormat.decimalPattern();
    final strong = TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600);
    final card = Semantics(
      button: true,
      child: MergeSemantics(
        child: GlassPanel(
          onTap: _open,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset, vertical: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Daily targets'), style: context.secondaryText),
                    const SizedBox(height: AppSpacing.xs),
                    // Whole phrases that wrap at large text, never cut off.
                    Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: AppSpacing.xs,
                      children: [
                        Text(tr('{0} kcal', [number.format(targets.calories)]), style: strong),
                        Text(tr('{0} g protein', [targets.proteinG])),
                        Text(tr('{0} g carbs', [targets.carbsG])),
                        Text(tr('{0} g fat', [targets.fatG])),
                      ],
                    ),
                  ],
                ),
              ),
              ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
            ],
          ),
        ),
      ),
    );
    return Padding(padding: EdgeInsets.only(top: widget.top), child: card);
  }
}
