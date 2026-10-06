import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../db/repositories/profile_repository.dart';
import '../models/user_profile.dart';
import '../state/auth_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// Screen 10: appearance, units, language, body profile, account.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final user = context.watch<AuthController>().user;
    return GlassScaffold(
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: [
          const ScreenHeader(title: 'Settings', showBack: true),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: AdaptiveSplit(
              breakpoint: 820,
              start: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Account
                  GlassPanel(
                    child: Row(
                      children: [
                        UserAvatar(name: user?.displayName ?? '', size: 52),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user?.displayName ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                user?.email ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        GlassButton(
                          label: 'Edit',
                          icon: Icons.edit_outlined,
                          height: 40,
                          onPressed: () =>
                              _editName(context, user?.displayName ?? ''),
                        ),
                      ],
                    ),
                  ),

                  const SectionLabel('Appearance'),
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Theme',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            for (final preset in AppPalettes.all) ...[
                              Expanded(
                                child: _ThemeSwatch(
                                  palette: preset,
                                  selected: preset.id == settings.palette.id,
                                  onTap: () => settings.setPalette(preset),
                                ),
                              ),
                              if (preset != AppPalettes.all.last)
                                const SizedBox(width: AppSpacing.sm),
                            ],
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const Text(
                          'Background',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        SizedBox(
                          height: 132,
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
                        const SizedBox(height: AppSpacing.md),
                        Divider(color: p.glassBorder),
                        // List tiles paint their ink on the nearest Material,
                        // which the panel's fill would hide (a debug-mode
                        // error since the Flutter upgrade).
                        Material(
                          type: MaterialType.transparency,
                          child: SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Dark mode'),
                            subtitle: Text(
                              'Light glass themes arrive in Phase 3',
                              style: TextStyle(
                                color: p.textTertiary,
                                fontSize: 12,
                              ),
                            ),
                            value: true,
                            onChanged: null,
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
                  const SectionLabel('Preferences'),
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Weight units',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        GlassSegmented<WeightUnit>(
                          values: WeightUnit.values,
                          selected: settings.unit,
                          labelOf: (u) => u == WeightUnit.kg
                              ? 'Kilograms (kg)'
                              : 'Pounds (lb)',
                          onChanged: settings.setUnit,
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Default rest',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Used unless a routine sets its own.',
                                    style: TextStyle(fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            RestStepper(
                              seconds: settings.defaultRestSeconds,
                              onChanged: settings.setDefaultRestSeconds,
                            ),
                          ],
                        ),
                        Material(
                          type: MaterialType.transparency,
                          child: SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            activeTrackColor: p.success,
                            title: const Text('Alert when rest ends'),
                            subtitle: Text(
                              'Even with the phone locked',
                              style: TextStyle(
                                color: p.textTertiary,
                                fontSize: 12,
                              ),
                            ),
                            value: settings.restAlerts,
                            onChanged: settings.setRestAlerts,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Divider(color: p.glassBorder),
                        Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.language_rounded),
                            title: const Text('Language'),
                            trailing: Text(
                              'English',
                              style: TextStyle(color: p.textSecondary),
                            ),
                            onTap: () => showSnack(
                              context,
                              'More languages are coming in a later phase.',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SectionLabel('Body profile'),
                  const _BodyProfileCard(),

                  const SectionLabel('Coming soon'),
                  GlassPanel(
                    child: Row(
                      children: [
                        Icon(Icons.cloud_sync_outlined, color: p.textTertiary),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Text(
                            'Cloud sync & AI coach — Phase 4',
                            style: TextStyle(color: p.textTertiary),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: AppSpacing.xl),
                  GlassButton(
                    label: 'Log out',
                    icon: Icons.logout_rounded,
                    color: p.dangerText,
                    expand: true,
                    onPressed: () async {
                      final ok = await confirmDialog(
                        context,
                        title: 'Log out?',
                        message: 'Your workouts stay on this device.',
                        confirmLabel: 'Log out',
                      );
                      if (ok && context.mounted) {
                        Navigator.of(context).popUntil((r) => r.isFirst);
                        await context.read<AuthController>().signOut();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editName(BuildContext context, String current) async {
    final ctrl = TextEditingController(text: current);
    final formKey = GlobalKey<FormState>();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit profile'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Display name'),
            validator: (v) => Validators.required(v, 'Name'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, ctrl.text);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && context.mounted) {
      await context.read<AuthController>().updateDisplayName(name);
    }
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
      label: '${palette.name} theme',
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
              palette.name,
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

/// Height/weight — static fields stored in the single-row user_profile table.
class _BodyProfileCard extends StatefulWidget {
  const _BodyProfileCard();

  @override
  State<_BodyProfileCard> createState() => _BodyProfileCardState();
}

class _BodyProfileCardState extends State<_BodyProfileCard> {
  final _form = GlobalKey<FormState>();
  final _height = TextEditingController();
  final _weight = TextEditingController();
  WeightUnit? _shownUnit;
  UserProfile _profile = const UserProfile();
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final unit = context.watch<SettingsController>().unit;
    if (_loaded && unit != _shownUnit) _fill(unit);
  }

  Future<void> _load() async {
    _profile = await context.read<ProfileRepository>().get();
    if (!mounted) return;
    _loaded = true;
    _fill(context.read<SettingsController>().unit);
    setState(() {});
  }

  void _fill(WeightUnit unit) {
    _shownUnit = unit;
    _height.text = _profile.heightCm == null
        ? ''
        : formatNumber(_profile.heightCm!);
    _weight.text = _profile.weightKg == null
        ? ''
        : formatNumber(unit.fromKg(_profile.weightKg!));
  }

  @override
  void dispose() {
    _height.dispose();
    _weight.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;
    final unit = context.read<SettingsController>().unit;
    final h = _height.text.trim().isEmpty
        ? null
        : Validators.parseDouble(_height.text);
    final w = _weight.text.trim().isEmpty
        ? null
        : unit.toKg(Validators.parseDouble(_weight.text)!);
    setState(() => _saving = true);
    _profile = UserProfile(heightCm: h, weightKg: w);
    await context.read<ProfileRepository>().save(_profile);
    if (!mounted) return;
    setState(() => _saving = false);
    showSnack(context, 'Body profile saved.');
  }

  @override
  Widget build(BuildContext context) {
    final unit = context.watch<SettingsController>().unit;
    final formatter = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return GlassPanel(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _height,
                    enabled: _loaded,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: formatter,
                    decoration: const InputDecoration(labelText: 'Height (cm)'),
                    validator: (v) =>
                        Validators.optionalPositiveDouble(v, max: 300),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _weight,
                    enabled: _loaded,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: formatter,
                    decoration: InputDecoration(
                      labelText: 'Weight (${unit.label})',
                    ),
                    validator: (v) =>
                        Validators.optionalPositiveDouble(v, max: 1000),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(
              label: 'Save profile',
              height: 46,
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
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
      label: '${style.label} background',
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
                    color: selected ? p.accent : p.glassBorder,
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
