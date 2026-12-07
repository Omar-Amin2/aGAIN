import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/pro_features.dart';
import '../../l10n/l10n.dart';
import '../../services/upsell_policy.dart';
import '../../state/pro_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/backdrop.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/barbell.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/pro_gate.dart';

/// Language & appearance page under Settings › Language & appearance.
class LanguageAppearancePage extends StatelessWidget {
  const LanguageAppearancePage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
        children: [
          SectionLabel(tr('Language')),
          const _LanguageCard(),
          SectionLabel(tr('Appearance')),
          const _AppearanceCard(),
        ],
      );
}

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
    final looksUsable = pro.proLooksUsable;
    final shownTheme = settings.previewPalette?.id ?? AppPalettes.forPro(settings.palette.id, hasPro: looksUsable);
    final shownBackdrop = settings.previewBackdrop ?? settings.backdrop.forPro(hasPro: looksUsable);
    final p = context.palette;
    final tryingOn = settings.previewPalette != null
        ? tr(settings.previewPalette!.name)
        : settings.previewBackdrop?.label;
    final palettes = [...AppPalettes.all, if (pro.salesOpen) ...AppPalettes.pro];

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
                runSpacing: AppSpacing.xs,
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
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.md),
          _SwatchGrid(
            children: [
              for (final preset in palettes)
                _ThemeSwatch(
                  palette: AppPalettes.resolve(preset.id, brightness),
                  selected: preset.id == shownTheme,
                  pro: AppPalettes.isPro(preset.id),
                  onTap: () => !AppPalettes.isPro(preset.id) || looksUsable
                      ? (settings..endPreview()).setPalette(preset)
                      : settings.preview(palette: preset),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            tr('Background'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.md),
          _SwatchGrid(
            children: [
              for (final style in BackdropStyle.values)
                _BackdropSwatch(
                  style: style,
                  selected: style == shownBackdrop,
                  onTap: () => !style.isPro || looksUsable
                      ? (settings..endPreview()).setBackdrop(style)
                      : settings.preview(backdrop: style),
                ),
            ],
          ),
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
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: GlassSegmented<AppLanguage>(
          values: AppLanguage.values,
          selected: settings.language,
          labelOf: (l) => switch (l) {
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

/// Non-scrolling 3-column grid so all theme and background swatches stay
/// visible together without horizontal scrolling or label clipping.
class _SwatchGrid extends StatelessWidget {
  const _SwatchGrid({required this.children});
  final List<Widget> children;

  static const _columns = 3;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += _columns) {
      if (i > 0) rows.add(const SizedBox(height: AppSpacing.sm));
      final rowChildren = <Widget>[];
      for (var col = 0; col < _columns; col++) {
        if (col > 0) rowChildren.add(const SizedBox(width: AppSpacing.sm));
        final index = i + col;
        rowChildren.add(
          index < children.length ? Expanded(child: children[index]) : const Spacer(),
        );
      }
      rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: rowChildren));
    }
    return Column(children: rows);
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
  final bool pro;

  @override
  Widget build(BuildContext context) {
    return _SwatchTile(
      height: 68,
      label: tr(palette.name),
      semanticsLabel: pro ? tr('{0} theme, Pro', [tr(palette.name)]) : tr('{0} theme', [tr(palette.name)]),
      selected: selected,
      pro: pro,
      backgroundColor: palette.base,
      onTap: onTap,
      child: Center(
        child: PlateGlyph(
          color: palette.primary,
          size: 40,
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
    return _SwatchTile(
      height: 84,
      label: style.label,
      semanticsLabel: style.isPro ? tr('{0} background, Pro', [style.label]) : tr('{0} background', [style.label]),
      selected: selected,
      pro: style.isPro,
      onTap: onTap,
      child: Positioned.fill(
        child: Backdrop(
          style: style,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// Shared swatch tile for both Theme and Background grids with unified
/// `p.selectionEdge` rim and directional corner badges.
class _SwatchTile extends StatelessWidget {
  const _SwatchTile({
    required this.height,
    required this.label,
    required this.semanticsLabel,
    required this.selected,
    required this.pro,
    required this.onTap,
    required this.child,
    this.backgroundColor,
  });

  final double height;
  final String label;
  final String semanticsLabel;
  final bool selected;
  final bool pro;
  final VoidCallback onTap;
  final Widget child;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: duration,
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: selected ? p.selectionEdge : p.glassBorder,
                  width: selected ? 2 : 1,
                ),
                color: backgroundColor,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  child,
                  if (selected)
                    PositionedDirectional(
                      top: 4,
                      end: 4,
                      child: ExcludeSemantics(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.base,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: p.selectionEdge,
                          ),
                        ),
                      ),
                    ),
                  if (pro)
                    selected
                        ? const PositionedDirectional(
                            bottom: 4,
                            start: 4,
                            child: ExcludeSemantics(child: ProBadge()),
                          )
                        : const PositionedDirectional(
                            top: 4,
                            end: 4,
                            child: ExcludeSemantics(child: ProBadge()),
                          ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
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
