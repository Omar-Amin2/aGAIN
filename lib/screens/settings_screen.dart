import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../db/repositories/profile_repository.dart';
import '../models/body_measurement.dart';
import '../models/user_profile.dart';
import '../services/prefill_policy.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/cloud_settings_card.dart';
import '../widgets/glass.dart';
import '../widgets/health_settings.dart';
import '../widgets/measurement_sheet.dart';
import '../widgets/pro_gate.dart';
import '../widgets/rest_timer_settings.dart';
import '../widgets/week_start_setting.dart';
import 'body_screen.dart';
import 'pro_screen.dart';
import 'data_settings.dart';
import 'tips_screen.dart';
import 'training_settings_screen.dart';
import '../l10n/l10n.dart';

/// Screen 10: your name, the optional backup and Pro, the rest timer
/// ([RestTimerSettings]), appearance (light or dark, preset, background),
/// units, week start, how sets are rated and pre-filled, the body (body
/// weight, which opens Measures, and height), and
/// Apple Health (opt-in, where the phone has it), and your data (export,
/// import, backup files, Recently deleted, erase).
/// The app needs no account: backup is a choice, made from here.
///
/// Each platform gets its own chrome: an [AppBar] on Android, a
/// [CupertinoNavigationBar] on iOS. The body is the same.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.isIOS) {
      return GlassScaffold(
        appBar: AppBar(title: Text(tr('Settings'))),
        body: const _SettingsBody(),
      );
    }
    final p = context.palette;
    return CupertinoPageScaffold(
      backgroundColor: p.base,
      navigationBar: CupertinoNavigationBar(
        // One node: the SDK's back button puts its label on a child of the
        // node that takes the tap.
        leading: const MergeSemantics(child: CupertinoNavigationBarBackButton()),
        middle: Text(tr('Settings')),
        // Translucent, so the bar blurs the backdrop behind it like glass.
        backgroundColor: p.base.withValues(alpha: 0.7),
        border: Border(bottom: BorderSide(color: p.glassBorder, width: 0.5)),
      ),
      // CupertinoPageScaffold provides no Material, which list tiles and
      // text fields paint on, and no Scaffold for SnackBars to appear in.
      child: const GlassScaffold(body: _SettingsBody()),
    );
  }
}

class _SettingsBody extends StatelessWidget {
  const _SettingsBody();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final brightness = Theme.of(context).brightness;
    final pro = context.watch<ProController>();
    // The look on screen: a Pro one only with Pro (AppPalettes.forPro).
    final shownTheme = AppPalettes.forPro(settings.palette.id, hasPro: pro.isPro);
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: AdaptiveSplit(
            breakpoint: 820,
            start: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _NameCard(),
                const SizedBox(height: AppSpacing.md),
                // Level, equipment, steps and the six level switches.
                const TrainingSettingsEntry(),

                // Optional, and only when the lifter asks: no account is
                // needed anywhere, and Pro never comes up by itself here.
                SectionLabel(tr('Backup and Pro')),
                const CloudSettingsCard(),

                // Rest between sets: the switch, the times, the alert and
                // what the phone allows it (roadmap §3.12).
                SectionLabel(tr('Rest timer')),
                const RestTimerSettings(),

                SectionLabel(tr('Appearance')),
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        tr('Mode'),
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      GlassSegmented<ThemeMode>(
                        values: const [ThemeMode.system, ThemeMode.light, ThemeMode.dark],
                        selected: settings.themeMode,
                        labelOf: (m) => switch (m) {
                          ThemeMode.system => tr('System'),
                          ThemeMode.light => tr('Light'),
                          ThemeMode.dark => tr('Dark'),
                        },
                        iconOf: (m) => switch (m) {
                          ThemeMode.system => AppIcons.systemMode,
                          ThemeMode.light => AppIcons.lightMode,
                          ThemeMode.dark => AppIcons.darkMode,
                        },
                        onChanged: settings.setThemeMode,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        tr('Theme'),
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        children: [
                          for (final preset in AppPalettes.all) ...[
                            Expanded(
                              child: _ThemeSwatch(
                                // As it looks in the mode on screen now.
                                palette: AppPalettes.resolve(preset.id, brightness),
                                selected: preset.id == shownTheme,
                                onTap: () => settings.setPalette(preset),
                              ),
                            ),
                            if (preset != AppPalettes.all.last)
                              const SizedBox(width: AppSpacing.sm),
                          ],
                        ],
                      ),
                      // Pro's looks, once Pro is on sale (nothing to show a
                      // dead end for before). Without Pro, a tap opens Pro.
                      if (pro.salesOpen) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            Text(tr('Pro looks'), style: const TextStyle(fontWeight: FontWeight.w600)),
                            const SizedBox(width: AppSpacing.sm),
                            const ProBadge(),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            for (final preset in AppPalettes.pro) ...[
                              Expanded(
                                child: _ThemeSwatch(
                                  palette: AppPalettes.resolve(preset.id, brightness),
                                  selected: preset.id == shownTheme,
                                  onTap: () => pro.isPro
                                      ? settings.setPalette(preset)
                                      : ProScreen.push(context, feature: ProFeature.themes),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                            ],
                            // The free row's third column, so swatches line up.
                            const Spacer(),
                          ],
                        ),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        tr('Background'),
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      SizedBox(
                        // Swatch, gap and a label line, which grows with
                        // the text size (up to 200%).
                        height: math.max(
                            136, 104 + 6 + MediaQuery.textScalerOf(context).scale(12.5 * 1.6)),
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: BackdropStyle.values.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: AppSpacing.sm),
                          itemBuilder: (_, i) {
                            final style = BackdropStyle.values[i];
                            return _BackdropSwatch(
                              style: style,
                              selected: style == settings.backdrop,
                              onTap: () => settings.setBackdrop(style),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            end: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionLabel(tr('Preferences')),
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        tr('Language'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      GlassSegmented<AppLanguage>(
                        values: AppLanguage.values,
                        selected: settings.language,
                        // Each language in its own words, so it can be found
                        // from either.
                        labelOf: (l) => switch (l) {
                          AppLanguage.system => tr('Phone'),
                          AppLanguage.english => tr('English'),
                          AppLanguage.arabic => 'العربية',
                        },
                        onChanged: settings.setLanguage,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        tr('Weight units'),
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      GlassSegmented<WeightUnit>(
                        values: WeightUnit.values,
                        selected: settings.unit,
                        labelOf: (u) => u == WeightUnit.kg
                            ? tr('Kilograms (kg)')
                            : tr('Pounds (lb)'),
                        onChanged: settings.setUnit,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      const WeekStartSetting(),
                      // "Rate each set" is in Training (above), with its
                      // level default, its reset and its count: one place
                      // for it in Settings (owner feedback, UX round 2).
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        tr('Pre-fill sets from'),
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr('What a routine\'s sets start at: your last workout, or its targets.'),
                        style: TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      GlassSegmented<PrefillFrom>(
                        values: PrefillFrom.values,
                        selected: settings.prefillFrom,
                        labelOf: prefillFromLabel,
                        onChanged: settings.setPrefillFrom,
                      ),
                    ],
                  ),
                ),
                SectionLabel(tr('Body profile')),
                const _BodyProfileCard(),

                // Opt-in, and only where the phone has a health store.
                const HealthSettingsSection(),

                // Where the gestures Hevy and Strong hide are (owner, 11 Oct).
                SectionLabel(tr('Help')),
                const _TipsRow(),

                // Files on this phone: export, import, backup to a file,
                // Recently deleted and the erase. Never paywalled.
                const DataSettingsSection(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The lifter's name, for Home's greeting. Optional, and saved as it is
/// typed.
class _NameCard extends StatefulWidget {
  const _NameCard();

  @override
  State<_NameCard> createState() => _NameCardState();
}

class _NameCardState extends State<_NameCard> {
  late final _name = TextEditingController(text: context.read<SettingsController>().displayName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = context.select<SettingsController, String>((s) => s.displayName);
    return GlassPanel(
      // A form field: 480 dp at most on a tablet (roadmap P6).
      contentMaxWidth: kFormMaxWidth,
      child: Row(
        children: [
          ExcludeSemantics(child: UserAvatar(name: name, size: 52)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              inputFormatters: [LengthLimitingTextInputFormatter(40)],
              decoration: InputDecoration(
                labelText: tr('Your name'),
                helperText: tr('For the greeting on Home'),
                helperStyle: TextStyle(color: p.textTertiary, fontSize: 12),
              ),
              onChanged: context.read<SettingsController>().setDisplayName,
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.palette,
    required this.selected,
    required this.onTap,
  });
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: tr('{0} theme', [tr(palette.name)]),
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 64,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: selected ? p.textPrimary : p.glassBorder,
                  width: selected ? 2 : 1,
                ),
                color: palette.base,
              ),
              // The preset's base with its primary plate on it.
              child: Center(
                child: PlateGlyph(
                  color: palette.primary,
                  size: 40,
                  icon: selected ? Icons.check_rounded : null,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tr(palette.name),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? p.textPrimary : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The body profile: body weight, logged as measurements ("Body weight
/// 82.4 kg · Oct 1 · Log", logging.md §16.3), and the height, saved on the
/// single-row `user_profile` table. The profile's old weight is no longer
/// edited here: it stays only as the timeline's fallback (§16.1).
class _BodyProfileCard extends StatefulWidget {
  const _BodyProfileCard();

  @override
  State<_BodyProfileCard> createState() => _BodyProfileCardState();
}

class _BodyProfileCardState extends State<_BodyProfileCard> {
  final _form = GlobalKey<FormState>();
  final _height = TextEditingController();
  UserProfile _profile = const UserProfile();
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _profile = await context.read<ProfileRepository>().get();
    if (!mounted) return;
    _loaded = true;
    _height.text = _profile.heightCm == null ? '' : formatNumber(_profile.heightCm!);
    setState(() {});
  }

  @override
  void dispose() {
    _height.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;
    final h = _height.text.trim().isEmpty ? null : Validators.parseDouble(_height.text);
    setState(() => _saving = true);
    // The weight read is saved back as it was.
    _profile = UserProfile(heightCm: h, weightKg: _profile.weightKg);
    await context.read<ProfileRepository>().save(_profile);
    if (!mounted) return;
    setState(() => _saving = false);
    showSnack(context, tr('Body profile saved.'));
  }

  @override
  Widget build(BuildContext context) {
    final formatter = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return GlassPanel(
      // A form: 480 dp at most on a tablet (roadmap P6).
      contentMaxWidth: kFormMaxWidth,
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _BodyWeightRow(),
            const _BodyweightVolumeSwitch(),
            const Divider(height: AppSpacing.xl),
            TextFormField(
              controller: _height,
              enabled: _loaded,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: formatter,
              decoration: InputDecoration(labelText: tr('Height (cm)')),
              validator: (v) => Validators.optionalPositiveDouble(v, max: 300),
            ),
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(
              label: tr('Save profile'),
              height: 48,
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Body weight · 82.4 kg · Oct 1" with Log: the row opens Measures, Log
/// the add sheet for a weigh-in.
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
    // One button that reads its lines: "Body weight, 82.4 kg · Oct 1, …".
    final info = MergeSemantics(
      child: Semantics(
        button: true,
        hint: tr('Opens Measures'),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: () => openBodyScreen(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(tr('Body weight'), style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(value, style: AppType.numeral(20, color: p.textPrimary)),
                      Text(tr('Waist, body fat and more in Measures'), style: context.secondaryText),
                    ],
                  ),
                ),
                ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
    final log = AdaptiveTextButton(label: tr('Log'), onPressed: () => _log(context));
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, log]);
    }
    return Row(children: [Expanded(child: info), const SizedBox(width: AppSpacing.xs), log]);
  }
}

/// Settings' "Count body weight in volume" (logging.md §17.1): on, a
/// pull-up, dip or push-up adds the share of the body weight it lifts, on
/// the day it was done; off, only weight added to it counts.
class _BodyweightVolumeSwitch extends StatelessWidget {
  const _BodyweightVolumeSwitch();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    // The tile's ink paints on the nearest Material, which the panel's fill
    // would hide.
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        activeTrackColor: p.success,
        title: Text(tr('Count body weight in volume'), style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          tr('Pull-ups, dips and push-ups add the share of your body weight they lift, from your weigh-in that day.'),
          style: context.secondaryText,
        ),
        value: settings.bodyweightInVolume,
        onChanged: settings.setBodyweightInVolume,
      ),
    );
  }
}

class _BackdropSwatch extends StatelessWidget {
  const _BackdropSwatch({
    required this.style,
    required this.selected,
    required this.onTap,
  });
  final BackdropStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: tr('{0} background', [style.label]),
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 84,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 104,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: selected ? p.selectionEdge : p.glassBorder,
                    width: selected ? 2 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Backdrop(style: style, child: const SizedBox.expand()),
              ),
              const SizedBox(height: 6),
              Text(
                style.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? p.textPrimary : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings' "Tips & gestures": opens the list of first-time tips.
class _TipsRow extends StatelessWidget {
  const _TipsRow();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          minTileHeight: 56,
          leading: Icon(Icons.lightbulb_outline_rounded, color: p.accentText),
          title: Text(tr('Tips & gestures'), style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(tr('Swipes, taps and menus that are easy to miss'), style: context.secondaryText),
          trailing: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
          onTap: () => openTipsScreen(context),
        ),
      ),
    );
  }
}
