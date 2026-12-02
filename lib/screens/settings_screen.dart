import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../state/nutrition_profile.dart';
import 'nutrition_screen.dart' show openNutrition;
import '../widgets/height_field.dart';
import '../config/app_info.dart';
import '../config/pro_features.dart';
import '../db/repositories/profile_repository.dart';
import '../models/body_measurement.dart';
import '../models/experience_level.dart';
import '../models/user_profile.dart';
import '../services/health_exporter.dart';
import '../services/prefill_policy.dart';
import '../state/account_controller.dart';
import '../app_routes.dart';
import '../state/body_store.dart';
import '../state/coach_gate.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/common.dart';
import '../widgets/effort_picker.dart';
import '../widgets/help_links.dart';
import '../widgets/cloud_settings_card.dart';
import '../widgets/glass.dart';
import '../widgets/health_settings.dart';
import '../widgets/measurement_sheet.dart';
import '../widgets/plan_with_ai.dart';
import '../widgets/pro_gate.dart';
import '../widgets/pro_status.dart';
import '../widgets/rest_timer_settings.dart';
import '../widgets/session/workout_settings_sheet.dart' show keepScreenAwakeDetail, keepScreenAwakeTitle;
import '../widgets/sync_widgets.dart';
import '../widgets/week_start_setting.dart';
import 'body_screen.dart';
import '../services/upsell_policy.dart';
import 'data_settings.dart';
import 'tips_screen.dart';
import 'training_settings_screen.dart';
import '../l10n/l10n.dart';

/// Screen 10: Settings. On top, the lifter's card ([_AccountCard]: the
/// name, the account and Pro's line); then the groups, each its own page
/// ([SettingsGroup]; owner, 13 Oct: one long page was "cluttered and hard to
/// reach things"). Regrouped 22 Oct (owner: the rest-over sound was "buried
/// under workout", sign-in "under backup not profile"). The app needs no
/// account: backup is a choice, made from the card or Backup & data.
///
/// Every page has the app's own [AppBar] ([SettingsPageScaffold]), on iOS
/// too: Cupertino's bar made Settings look like another app (owner, 13 Oct).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  /// The card's two taps: the account's page, and Pro.
  static const accountKey = ValueKey('settings.account');
  static const proKey = ValueKey('settings.pro');

  /// Opens [group]'s page.
  static Future<void> openGroup(BuildContext context, SettingsGroup group) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: RouteSettings(name: '/settings/${group.name}'),
        builder: (_) => SettingsGroupScreen(group: group),
      ));

  @override
  Widget build(BuildContext context) {
    final health = context.read<HealthExport?>();
    return SettingsPageScaffold(
      title: tr('Settings'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
        children: [
          const RepaintBoundary(child: _AccountCard()),
          const SizedBox(height: AppSpacing.md),
          for (final group in SettingsGroup.values)
            if (group != SettingsGroup.account) ...[
              // Body & health names the health app only where its page has
              // the row: not on Android, nor an iPad without Health (F275).
              if (group == SettingsGroup.body && health != null)
                ValueListenableBuilder<bool>(
                  valueListenable: health.available,
                  builder: (_, available, _) => _GroupRow(
                    group: group,
                    detail: available ? tr('Height, body weight, nutrition, {0}', [health.exporter.name]) : null,
                  ),
                )
              else
                _GroupRow(group: group),
              const SizedBox(height: AppSpacing.sm),
            ],
        ],
      ),
    );
  }
}

/// Settings' groups, in the order the hub lists them.
enum SettingsGroup {
  // The lifter's card on the hub opens this one: the name, signing in and
  // the account's cloud backup.
  account('Account', 'Your name, sign-in and cloud backup', Icons.person_outline_rounded),
  workout('Workout', 'Level, rating sets, units, week start, pre-fill, rest times', Icons.fitness_center_rounded),
  // Out of Workout's rest timer (owner, 22 Oct): what happens when a rest
  // ends, and the lock screen.
  alerts('Sounds & alerts', 'Rest-over sound, vibration, lock screen', Icons.notifications_none_rounded),
  appearance('Appearance', 'Mode, theme, background, language', Icons.palette_outlined),
  body('Body & health', 'Height, body weight, nutrition', Icons.accessibility_new_rounded),
  // Both backups in one place (owner, 22 Oct): the account's copy in the
  // cloud and the file, with export, import and the erase.
  data('Backup & data', 'Cloud backup, backup files, export, import, Recently deleted', Icons.folder_outlined),
  ai(kPlanWithAiLabel, kPlanWithAiDetail, Icons.auto_awesome_outlined),
  help('Help & about', 'Tips, the effort guide, feedback', Icons.help_outline_rounded);

  const SettingsGroup(this._title, this._summary, this.icon);
  final String _title;
  final String _summary;
  final IconData icon;

  String get title => tr(_title);
  String get summary => tr(_summary);
}

/// "Settings › Backup & data › Add a shared routine": a place in Settings as the
/// lifter reads it, built from the group's own title (and [row]'s), so a
/// renamed group can't leave a path behind it (the 13 Oct regroup did).
/// '›' mirrors itself in Arabic.
String settingsPath(SettingsGroup group, [String? row]) =>
    [tr('Settings'), group.title, if (row != null) tr(row)].join(' › ');

class _GroupRow extends StatelessWidget {
  const _GroupRow({required this.group, this.detail});
  final SettingsGroup group;

  /// In place of the summary.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
      onTap: () => SettingsScreen.openGroup(context, group),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Icon(group.icon, color: p.accentText),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(group.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  Text(detail ?? group.summary, style: context.secondaryText),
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

/// A Settings page's chrome: the [AppBar] every pushed screen has.
class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassScaffold(appBar: AppBar(title: Text(title)), body: child);
}

/// One group's page.
class SettingsGroupScreen extends StatelessWidget {
  const SettingsGroupScreen({super.key, required this.group});
  final SettingsGroup group;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
        title: group.title,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
          children: switch (group) {
            SettingsGroup.account => [
                const _NameCard(),
                // Optional, and only when the lifter asks: no account is
                // needed anywhere.
                SectionLabel(tr('Sign-in and backup')),
                const CloudSettingsCard(forAccount: true),
                const _CoachRow(),
                const _ClientsRow(),
              ],
            SettingsGroup.workout => [
                // Level, how sets are rated, equipment, gyms, steps and the
                // level switches.
                const TrainingSettingsEntry(),
                // The short, plain settings people look for, above the rest
                // times.
                SectionLabel(tr('Units, weeks and pre-fill')),
                const _LoggingCard(),
                // Rest between sets: the switch and the times (roadmap
                // §3.12); what the end of a rest does is Sounds & alerts'.
                SectionLabel(tr('Rest timer')),
                const RestTimerSettings(rows: RestRows.times),
                // Also in the workout's own sheet.
                SectionLabel(tr('During a workout')),
                const _DuringWorkoutCard(),
              ],
            SettingsGroup.alerts => const [RestTimerSettings(rows: RestRows.alerts)],
            SettingsGroup.appearance => [const _AppearanceCard(), SectionLabel(tr('Language')), const _LanguageCard()],
            SettingsGroup.body => const [
                _BodyProfileCard(),
                // Opt-in, and only where the phone has a health store.
                HealthSettingsSection(),
              ],
            SettingsGroup.ai => const [PlanWithAiSection()],
            // The account's cloud copy, then files on this phone: export,
            // import, backup to a file, Recently deleted and the erase. Never
            // paywalled.
            SettingsGroup.data => [
                SectionLabel(tr('Cloud backup')),
                const CloudSettingsCard(),
                const DataSettingsSection(),
              ],
            SettingsGroup.help => const [_HelpCard()],
          },
        ),
      );
}

/// The way to Settings › Account › Coach, only while the coach switch is on (spec §14);
/// the screen itself asks for an account and Back up & sync.
class _CoachRow extends StatelessWidget {
  const _CoachRow();

  @override
  Widget build(BuildContext context) {
    if (!context.watch<CoachGate>().enabled) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: GlassPanel(
        onTap: () => Navigator.of(context).pushNamed(AppRoutes.myCoach),
        child: Row(
          children: [
            Icon(Icons.sports_rounded, color: p.accentText),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Coach'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  Text(tr('Link with your coach and choose what they see'), style: context.secondaryText),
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

/// The way to the coach's own side, Clients and inviting, for any account
/// while Coach is on ([CoachGate.canCoach]). Settings is where the app's gear leads and has no other menu, so
/// the entry sits beside the lifter's Coach row.
class _ClientsRow extends StatelessWidget {
  const _ClientsRow();

  @override
  Widget build(BuildContext context) {
    if (!context.watch<CoachGate>().canCoach) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: GlassPanel(
        onTap: () => Navigator.of(context).pushNamed(AppRoutes.clients),
        child: Row(
          children: [
            Icon(Icons.groups_rounded, color: p.accentText),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Clients'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  Text(tr('Invite and manage the people you coach'), style: context.secondaryText),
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

/// Light or dark, the theme (Pro's looks in the same row once on sale),
/// the background.
///
/// Without Pro, a tap on a Pro look tries it on (owner, 19 Oct: a preview
/// before the paywall): the app shows it ([SettingsController.preview]),
/// and a line on top says so, with Get Pro to keep it and Cancel. Leaving the
/// page ends the preview; buying Pro from it keeps the look.
class _AppearanceCard extends StatefulWidget {
  const _AppearanceCard();

  @override
  State<_AppearanceCard> createState() => _AppearanceCardState();
}

class _AppearanceCardState extends State<_AppearanceCard> {
  late SettingsController _settings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = context.read<SettingsController>();
  }

  @override
  void dispose() {
    // Once the tree is settled: the app rebuilds its theme when the
    // preview ends.
    final settings = _settings;
    Future.microtask(settings.endPreview);
    super.dispose();
  }

  Future<void> _getPro(BuildContext context) async {
    final pro = context.read<ProController>();
    await ProGate.open(context, from: UpsellPlace.settings, feature: ProFeature.themes);
    if (!mounted) return;
    if (pro.proLooksUsable) await _settings.keepPreview();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final brightness = Theme.of(context).brightness;
    final pro = context.watch<ProController>();
    // The look on screen: a Pro one only with Pro (AppPalettes.forPro),
    // and every look until Pro is on sale (ProController.proLooksUsable);
    // a look being tried on, as it is.
    final looksUsable = pro.proLooksUsable;
    final shownTheme = settings.previewPalette?.id ?? AppPalettes.forPro(settings.palette.id, hasPro: looksUsable);
    final shownBackdrop = settings.previewBackdrop ?? settings.backdrop.forPro(hasPro: looksUsable);
    final p = context.palette;
    final tryingOn = settings.previewPalette != null
        ? tr(settings.previewPalette!.name)
        : settings.previewBackdrop?.label;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tryingOn != null) ...[
            Container(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
              decoration: BoxDecoration(
                color: p.glassFillStrong,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: p.textPrimary.withValues(alpha: 0.25)),
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                children: [
                  const ProBadge(),
                  Text(tr('Trying on {0}', [tryingOn]), style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextButton(onPressed: settings.endPreview, child: Text(tr('Cancel'))),
                  FilledButton(onPressed: () => _getPro(context), child: Text(tr('Get Pro to keep it'))),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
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
                    pro: AppPalettes.isPro(preset.id),
                    onTap: () => !AppPalettes.isPro(preset.id) || looksUsable
                        ? (settings..endPreview()).setPalette(preset)
                        : settings.preview(palette: preset),
                  ),
                ),
                if (preset != AppPalettes.all.last)
                  const SizedBox(width: AppSpacing.sm),
              ],
            ],
          ),
          // The rest of Pro's looks, once Pro is on sale, under the same
          // Theme label (owner, 19 Oct: a second "Pro looks" heading read as
          // something other than a theme). Each swatch carries its PRO tag.
          if (pro.salesOpen) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                for (final preset in AppPalettes.pro) ...[
                  Expanded(
                    child: _ThemeSwatch(
                      palette: AppPalettes.resolve(preset.id, brightness),
                      selected: preset.id == shownTheme,
                      pro: true,
                      onTap: () => looksUsable
                          ? (settings..endPreview()).setPalette(preset)
                          : settings.preview(palette: preset),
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
                  selected: style == shownBackdrop,
                  onTap: () => !style.isPro || looksUsable
                      ? (settings..endPreview()).setBackdrop(style)
                      : settings.preview(backdrop: style),
                );
              },
            ),
          ),
          // Blue plate, Garage and three backgrounds launched free and join
          // Pro when it goes on sale (EarlyAccess); until then, say so.
          if (!pro.salesOpen) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(tr('Looks marked PRO are free until Pro goes on sale.'), style: context.secondaryText),
          ],
        ],
      ),
    );
  }
}

class _LanguageCard extends StatelessWidget {
  const _LanguageCard();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    return GlassPanel(
      // Left to right in every language (owner, 19 Oct): picking Arabic
      // flipped the segments' order under the finger, so the choice seemed
      // to jump. Each label still reads in its own script.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: GlassSegmented<AppLanguage>(
        values: AppLanguage.values,
        selected: settings.language,
        // Each language in its own words, so it can be found from either;
        // the phone's (or tablet's) is "System", as Mode says.
        labelOf: (l) => switch (l) {
          // One name for "follow the device", as Mode's segment above says it.
          AppLanguage.system => tr('System'),
          AppLanguage.english => tr('English'),
          AppLanguage.arabic => 'العربية',
        },
        onChanged: settings.setLanguage,
        ),
      ),
    );
  }
}

/// Weight units, the week's first day, and what sets pre-fill from. "Rate
/// each set" is in Training, with its level default (owner, UX round 2).
class _LoggingCard extends StatelessWidget {
  const _LoggingCard();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Weight units'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<WeightUnit>(
            values: WeightUnit.values,
            selected: settings.unit,
            labelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
            // "kg" and "lb" when the names don't fit.
            shortLabelOf: (u) => u.label,
            onChanged: settings.setUnit,
          ),
          const SizedBox(height: AppSpacing.lg),
          const WeekStartSetting(),
          const SizedBox(height: AppSpacing.lg),
          Text(tr('Pre-fill sets from'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(tr('What a routine\'s sets start at: your last workout, or its targets.'),
              style: const TextStyle(fontSize: 13)),
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<PrefillFrom>(
            values: PrefillFrom.values,
            selected: settings.prefillFrom,
            labelOf: prefillFromLabel,
            onChanged: settings.setPrefillFrom,
          ),
        ],
      ),
    );
  }
}

/// "Keep screen awake" (H22), as the Workout settings sheet has it: found
/// here too, without starting a workout.
class _DuringWorkoutCard extends StatelessWidget {
  const _DuringWorkoutCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    return GlassPanel(
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          activeTrackColor: p.success,
          title: Text(tr(keepScreenAwakeTitle), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(tr(keepScreenAwakeDetail), style: context.secondaryText),
          value: settings.keepScreenAwake,
          onChanged: settings.setKeepScreenAwake,
        ),
      ),
    );
  }
}

/// The hub's first card (owner, 22 Oct): who the lifter is and where the
/// account stands, opening the account's page; under it, Pro as one quiet
/// line, opening the Pro screen (in place of the row with the sweeping
/// border: Settings felt dense, and Pro reads as part of the account).
/// Backup waiting for the lifter shows here, marked, not only a level down
/// (decisions.md: "Settings shows where the account stands").
class _AccountCard extends StatelessWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = context.select<SettingsController, String>((s) => s.displayName);
    // Selects, so sync's progress doesn't rebuild the hub.
    final attention = context.select<SyncController?, String?>((s) => s == null ? null : syncAttentionLine(s));
    final who = context.select<AccountController, String?>(
        (a) => a.status == AccountStatus.signedIn ? a.user?.email ?? a.user?.label ?? tr('Signed in') : null);
    final pro = context.watch<ProController>();
    final line = attention ?? who ?? tr('Sign in to back up your workouts');
    Widget tap({required Key key, required VoidCallback onTap, required Widget child}) => Semantics(
          button: true,
          child: InkWell(
            key: key,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: child),
            ),
          ),
        );
    final chevron = ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary));
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tap(
              key: SettingsScreen.accountKey,
              onTap: () => SettingsScreen.openGroup(context, SettingsGroup.account),
              child: Row(
                children: [
                  ExcludeSemantics(child: UserAvatar(name: name, size: 48)),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(name.isNotEmpty ? name : tr('Your profile'),
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (attention != null) ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(Icons.error_outline_rounded, size: 16, color: p.warningText),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                            ],
                            Expanded(child: Text(line, style: context.secondaryText)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  chevron,
                ],
              ),
            ),
            Divider(color: p.glassBorder, height: 1),
            tap(
              key: SettingsScreen.proKey,
              onTap: () => ProGate.open(context, from: UpsellPlace.settings),
              child: Row(
                children: [
                  const ProBadge(alsoForPro: true),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      proSettingsText(pro),
                      style: TextStyle(color: pro.billingIssue ? p.accentText : p.textSecondary),
                    ),
                  ),
                  chevron,
                ],
              ),
            ),
          ],
        ),
      ),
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
    this.pro = false,
  });
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  /// One of Pro's looks: a PRO badge on its corner.
  final bool pro;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: pro ? tr('{0} theme, Pro', [tr(palette.name)]) : tr('{0} theme', [tr(palette.name)]),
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
              child: Stack(
                children: [
                  Center(
                    child: PlateGlyph(
                      color: palette.primary,
                      size: 40,
                      icon: selected ? Icons.check_rounded : null,
                    ),
                  ),
                  if (pro) const PositionedDirectional(top: 4, end: 4, child: ExcludeSemantics(child: ProBadge())),
                ],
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
/// 82.4 kg · Oct 1 · Log", logging.md §16.3), and the height, in Settings'
/// unit (feet and inches with lb, [HeightField]) and saved on the
/// single-row `user_profile` table as the field is left (focus moves on,
/// or the page closes), as the name saves as it is typed: no Save button to
/// forget beside a switch that saves at once. The profile's old weight is no longer
/// edited here: it stays only as the timeline's fallback (§16.1).
class _BodyProfileCard extends StatefulWidget {
  const _BodyProfileCard();

  @override
  State<_BodyProfileCard> createState() => _BodyProfileCardState();
}

class _BodyProfileCardState extends State<_BodyProfileCard> {
  final _form = GlobalKey<FormState>();
  final _height = HeightController();
  UserProfile _profile = const UserProfile();
  bool _loaded = false;
  late ProfileRepository _repo;

  /// Settings' unit as last built: the save in [dispose] can't read it.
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
    // Left with Back while the field had focus.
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

  /// Saves the height when it changed and is valid (an invalid one stays
  /// unsaved, its error showing; an empty field saves none). Untouched, it
  /// reads back as stored, so nothing drifts through feet and inches.
  Future<void> _saveHeight() async {
    if (!_loaded) return;
    if (_heightError() != null) return;
    final h = _height.read(_unit).cm;
    if (h == _profile.heightCm) return;
    // The weight read is saved back as it was.
    _profile = UserProfile(heightCm: h, weightKg: _profile.weightKg);
    try {
      await _repo.save(_profile);
    } catch (e) {
      debugPrint('Height not saved: $e');
    }
  }

  /// Nutrition targets edit the height too: this one is saved first and
  /// read again after, so the two show the same and neither writes the
  /// other's old value back.
  Future<void> _openNutrition() async {
    await _saveHeight();
    if (!mounted) return;
    await openNutrition(context);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    _unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    return GlassPanel(
      // A form: 480 dp at most on a tablet (roadmap P6).
      contentMaxWidth: kFormMaxWidth,
      child: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _BodyWeightRow(),
            const _BodyweightVolumeSwitch(),
            const Divider(height: AppSpacing.xl),
            _NutritionRow(onOpen: _openNutrition),
            const Divider(height: AppSpacing.xl),
            HeightField(
              controller: _height,
              unit: _unit,
              enabled: _loaded,
              validator: _heightError,
              onFocusChange: (focused) {
                if (!focused) _saveHeight();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// "Nutrition targets · 2,450 kcal · 165 g protein": opens Nutrition
/// targets, or offers them while they aren't set up.
class _NutritionRow extends StatelessWidget {
  const _NutritionRow({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final setUp = context.select<NutritionProfile, bool>((n) => n.isSetUp);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: onOpen,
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
                      Text(
                        setUp
                            ? tr('Calories and macros from your measurements')
                            : tr('Not set up'),
                        style: context.secondaryText,
                      ),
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
      label: style.isPro ? tr('{0} background, Pro', [style.label]) : tr('{0} background', [style.label]),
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
                child: Backdrop(
                  style: style,
                  child: style.isPro
                      ? const Align(
                          alignment: AlignmentDirectional.topEnd,
                          child: Padding(
                            padding: EdgeInsets.all(4),
                            child: ExcludeSemantics(child: ProBadge()),
                          ),
                        )
                      : const SizedBox.expand(),
                ),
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
/// Help & about: the tips, the effort guide (in the scale sets are rated
/// in, RPE when off), the credits and licences, and the feedback form.
class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chosen = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final scale = chosen == EffortScale.off ? EffortScale.rpe : chosen;
    Widget row(IconData icon, String title, String? subtitle, VoidCallback onTap) => ListTile(
          minTileHeight: 56,
          leading: Icon(icon, color: p.accentText),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: subtitle == null ? null : Text(subtitle, style: context.secondaryText),
          trailing: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
          onTap: onTap,
        );
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            row(Icons.lightbulb_outline_rounded, tr('Tips & gestures'),
                tr('Swipes, taps and menus that are easy to miss'), () => openTipsScreen(context)),
            row(
              AppIcons.effortGuide,
              switch (scale) {
                EffortScale.rir => tr('RIR guide'),
                EffortScale.simple => tr('Effort guide'),
                _ => tr('RPE guide'),
              },
              tr('What each rating means'),
              () => showEffortGuide(context, scale),
            ),
            if (AppInfo.feedbackUrl case final url?)
              row(AppIcons.feedback, tr('Send feedback'), tr('What works, what doesn\'t, what\'s missing'),
                  () => HelpLinks.sendFeedback(ScaffoldMessenger.of(context), url)),
            row(AppIcons.about, tr('About & licences'), tr('Credits and open-source licences'),
                () => HelpLinks.showAbout(context)),
          ],
        ),
      ),
    );
  }
}
