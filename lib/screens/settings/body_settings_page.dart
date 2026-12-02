import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../db/repositories/profile_repository.dart';
import '../../l10n/l10n.dart';
import '../../models/body_measurement.dart';
import '../../models/user_profile.dart';
import '../../services/nutrition_calculator.dart';
import '../../state/body_store.dart';
import '../../state/nutrition_profile.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/units.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/health_settings.dart';
import '../../widgets/height_field.dart';
import '../../widgets/measurement_sheet.dart';
import '../../widgets/settings_primitives.dart';
import '../body_screen.dart';
import '../nutrition_screen.dart' show openNutrition, recentBodyFat;

/// Body page under Settings › Body.
class BodySettingsPage extends StatelessWidget {
  const BodySettingsPage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: const [
          _BodySection(),
          HealthSettingsSection(),
        ],
      );
}

class _BodySection extends StatefulWidget {
  const _BodySection();

  @override
  State<_BodySection> createState() => _BodySectionState();
}

class _BodySectionState extends State<_BodySection> {
  final _form = GlobalKey<FormState>();
  final _height = HeightController();
  UserProfile _profile = const UserProfile();
  bool _loaded = false;
  late ProfileRepository _repo;
  WeightUnit _unit = WeightUnit.kg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repo = context.read<ProfileRepository>();
  }

  Future<void> _load() async {
    _profile = await context.read<ProfileRepository>().get();
    if (!mounted) return;
    _loaded = true;
    _height.fill(_profile.heightCm);
    setState(() {});
  }

  @override
  void dispose() {
    _saveHeight();
    _height.dispose();
    super.dispose();
  }

  String? _heightError() {
    final (:cm, :error) = _height.read(_unit);
    if (error != null || cm == null) return error;
    if (cm <= 0) return tr('Must be greater than 0');
    if (cm > 300) return tr('Too large');
    return null;
  }

  Future<void> _saveHeight() async {
    if (!_loaded) return;
    if (_heightError() != null) return;
    final h = _height.read(_unit).cm;
    if (h == _profile.heightCm) return;
    _profile = UserProfile(heightCm: h, weightKg: _profile.weightKg);
    try {
      await _repo.save(_profile);
    } catch (e) {
      debugPrint('Height not saved: $e');
    }
  }

  Future<void> _setSex(NutritionSex sex) async {
    final nutrition = context.read<NutritionProfile>();
    if (nutrition.isSetUp && nutrition.birthYear != null) {
      await nutrition.save(
        sex: sex,
        birthYear: nutrition.birthYear!,
        activity: nutrition.activity,
        goal: nutrition.goal,
        customCalories: nutrition.customCalories,
        customProteinG: nutrition.customProteinG,
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(NutritionProfile.sexKey, sex.name);
    nutrition.reload();
  }

  Future<void> _editBirthYear(int? current) async {
    final year = await showGlassSheet<int>(
      context,
      builder: (_) => _BirthYearSheet(initialYear: current),
    );
    if (year == null || !mounted) return;
    final nutrition = context.read<NutritionProfile>();
    if (nutrition.isSetUp && nutrition.sex != null) {
      await nutrition.save(
        sex: nutrition.sex!,
        birthYear: year,
        activity: nutrition.activity,
        goal: nutrition.goal,
        customCalories: nutrition.customCalories,
        customProteinG: nutrition.customProteinG,
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(NutritionProfile.birthYearKey, year);
    nutrition.reload();
  }

  Future<void> _openNutrition() async {
    await _saveHeight();
    if (!mounted) return;
    await openNutrition(context);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    _unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final nutrition = context.watch<NutritionProfile>();
    final sex = nutrition.sex;
    final birthYear = nutrition.birthYear;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Your body')),
        GlassPanel(
          contentMaxWidth: kFormMaxWidth,
          padding: EdgeInsets.zero,
          child: Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: _BodyWeightRow(),
                ),
                Divider(height: 1, color: p.glassBorder),
                SettingsRow(
                  icon: Icons.straighten_rounded,
                  title: tr('All measurements & charts'),
                  onTap: () => openBodyScreen(context),
                ),
                Divider(height: 1, color: p.glassBorder),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: HeightField(
                    controller: _height,
                    unit: _unit,
                    enabled: _loaded,
                    validator: _heightError,
                    onFocusChange: (focused) {
                      if (!focused) _saveHeight();
                    },
                  ),
                ),
                Divider(height: 1, color: p.glassBorder),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        tr('Sex'),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final s in NutritionSex.values)
                            GlassChip(
                              label: tr(s.label),
                              selected: sex == s,
                              onTap: () => _setSex(s),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: p.glassBorder),
                SettingsRow(
                  icon: Icons.cake_outlined,
                  title: tr('Birth year'),
                  valueText: birthYear != null ? '$birthYear' : tr('Not set'),
                  onTap: () => _editBirthYear(birthYear),
                ),
              ],
            ),
          ),
        ),
        SectionLabel(tr('Nutrition')),
        GlassPanel(
          contentMaxWidth: kFormMaxWidth,
          padding: EdgeInsets.zero,
          child: _NutritionRow(
            heightCm: _profile.heightCm,
            onOpen: _openNutrition,
          ),
        ),
      ],
    );
  }
}

class _NutritionRow extends StatelessWidget {
  const _NutritionRow({required this.heightCm, required this.onOpen});

  final double? heightCm;
  final VoidCallback onOpen;

  String _summary(BuildContext context, NutritionProfile nutrition, BodyStore body) {
    if (!nutrition.isSetUp) return tr('Not set up');
    final targets = nutrition.targetsFor(
      heightCm: heightCm,
      weightKg: body.currentWeightKg,
      bodyFatPercent: recentBodyFat(body),
    );
    if (targets == null) return tr('Add your height and weight to see your targets.');
    final number = NumberFormat.decimalPattern();
    return tr('{0} kcal · {1} g protein', [number.format(targets.calories), targets.proteinG]);
  }

  @override
  Widget build(BuildContext context) {
    final nutrition = context.watch<NutritionProfile>();
    final body = context.watch<BodyStore>();
    return SettingsRow(
      icon: Icons.local_fire_department_outlined,
      title: tr('Nutrition targets'),
      subtitle: _summary(context, nutrition, body),
      onTap: onOpen,
    );
  }
}

class _BodyWeightRow extends StatelessWidget {
  const _BodyWeightRow();

  Future<void> _log(BuildContext context) async {
    final result = await showMeasurementSheet(context, kind: MeasurementKind.weight);
    if (result == null || result.deleted || !context.mounted) return;
    showSnack(context, measurementSavedMessage(result.measurement, edited: false));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final body = context.watch<BodyStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    const kind = MeasurementKind.weight;
    final latest = body.latest(kind);
    final profileKg = body.weightTimeline.profileWeightKg;
    final value = latest != null
        ? '${kind.format(latest.value, unit)} · ${DateFormat.MMMd().format(latest.measuredAt)}'
        : profileKg != null
            ? tr('{0} · from your profile', [kind.format(profileKg, unit)])
            : tr('Not logged yet');
    final info = MergeSemantics(
      child: Semantics(
        button: true,
        hint: tr('Opens Measures'),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: () => openBodyScreen(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(tr('Body weight'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                const SizedBox(height: 2),
                Text(value, style: AppType.numeral(22, color: p.textPrimary)),
              ],
            ),
          ),
        ),
      ),
    );
    final log = GlassButton(
      label: tr('Log'),
      icon: Icons.add_rounded,
      color: p.accentText,
      height: 48,
      onPressed: () => _log(context),
    );
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          info,
          const SizedBox(height: AppSpacing.sm),
          log,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: info),
        const SizedBox(width: AppSpacing.md),
        log,
      ],
    );
  }
}

class _BirthYearSheet extends StatefulWidget {
  const _BirthYearSheet({this.initialYear});

  final int? initialYear;

  @override
  State<_BirthYearSheet> createState() => _BirthYearSheetState();
}

class _BirthYearSheetState extends State<_BirthYearSheet> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialYear == null ? '' : '${widget.initialYear}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _error(String? v) {
    final year = int.tryParse(v?.trim() ?? '');
    if (year == null) return tr('Enter a year, like 1995');
    final age = clock.now().year - year;
    if (age < NutritionCalculator.minAge) {
      return tr('Targets are for {0} and older', [NutritionCalculator.minAge]);
    }
    if (age > NutritionCalculator.maxAge) return tr('Enter a year, like 1995');
    return null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop(int.parse(_controller.text.trim()));
  }

  @override
  Widget build(BuildContext context) => Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Birth year'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 4,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: tr('Birth year'), counterText: ''),
              validator: _error,
            ),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(label: tr('Save'), onPressed: _submit),
          ],
        ),
      );
}
