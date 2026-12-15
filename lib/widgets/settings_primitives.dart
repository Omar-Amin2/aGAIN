import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import 'glass.dart';

/// A Settings page's chrome: the [AppBar] every pushed screen has.
class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassScaffold(maxWidth: kFormMaxWidth, appBar: AppBar(title: Text(title)), body: child);
}

/// Canonical Settings row used across the Hub and subscreens.
///
/// Follows the Important-Only Subtext Rule: [subtitle] is omitted cleanly when
/// null so rows without essential live state or warnings stay crisp and quiet.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.rowKey,
    this.icon,
    this.iconColor,
    this.boxedIcon = false,
    required this.title,
    this.subtitle,
    this.valueText,
    this.badge,
    this.trailing,
    this.onTap,
    this.showChevron = true,
    this.isExternal = false,
    this.destructive = false,
    this.padding,
  });

  final Key? rowKey;
  final IconData? icon;
  final Color? iconColor;
  final bool boxedIcon;
  final String title;
  final String? subtitle;
  final String? valueText;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final bool isExternal;
  final bool destructive;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final resolvedIconColor = iconColor ?? (destructive ? p.dangerText : p.accentText);
    final titleWidget = Text(
      title,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 15.5,
        color: destructive ? p.dangerText : p.textPrimary,
      ),
    );
    final rowContent = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: padding ??
            const EdgeInsetsDirectional.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
        child: Row(
          children: [
            if (icon != null) ...[
              if (boxedIcon)
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: p.glassFill,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 19, color: resolvedIconColor),
                )
              else
                Icon(icon, size: 22, color: resolvedIconColor),
              const SizedBox(width: AppSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (badge == null)
                    titleWidget
                  else
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpacing.xs,
                      runSpacing: 2,
                      children: [titleWidget, badge!],
                    ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),
            if (valueText != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                flex: 0,
                child: Text(
                  valueText!,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontSize: 14, fontWeight: FontWeight.w500),
                ),
              ),
            ],
            if (trailing != null) ...[
              const SizedBox(width: AppSpacing.xs),
              trailing!,
            ] else if (onTap != null && showChevron) ...[
              const SizedBox(width: AppSpacing.xs),
              ExcludeSemantics(
                child: Icon(
                  isExternal ? Icons.open_in_new_rounded : Icons.chevron_right_rounded,
                  size: isExternal ? 18 : 22,
                  color: p.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (onTap == null) {
      return Material(
        key: rowKey,
        type: MaterialType.transparency,
        child: rowContent,
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        button: true,
        child: InkWell(
          key: rowKey,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: onTap,
          child: rowContent,
        ),
      ),
    );
  }
}

/// Collapsible disclosure card for long legal/consent summaries once already
/// reviewed or accepted.
class SettingsDisclosurePanel extends StatefulWidget {
  const SettingsDisclosurePanel({
    super.key,
    required this.title,
    this.summary,
    required this.child,
    this.initiallyExpanded = false,
  });

  final String title;
  final String? summary;
  final Widget child;
  final bool initiallyExpanded;

  @override
  State<SettingsDisclosurePanel> createState() => _SettingsDisclosurePanelState();
}

class _SettingsDisclosurePanelState extends State<SettingsDisclosurePanel> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.lg),
                onTap: () => setState(() => _expanded = !_expanded),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.md,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.title,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                              ),
                              if (widget.summary != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  widget.summary!,
                                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        ExcludeSemantics(
                          child: AnimatedRotation(
                            turns: _expanded ? 0.5 : 0,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(Icons.expand_more_rounded, color: p.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_expanded) ...[
              Divider(color: p.glassBorder, height: 1),
              Padding(
                padding: const EdgeInsetsDirectional.all(AppSpacing.lg),
                child: widget.child,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Visually isolated container for irreversible destructive actions at the bottom
/// of Account and Backup & data.
class SettingsDangerPanel extends StatelessWidget {
  const SettingsDangerPanel({
    super.key,
    this.title,
    required this.child,
  });

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = p.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: dark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: p.danger.withValues(alpha: dark ? 0.42 : 0.32)),
      ),
      padding: const EdgeInsetsDirectional.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AppSpacing.xs,
                end: AppSpacing.xs,
                bottom: AppSpacing.xs,
              ),
              child: Text(
                title!,
                style: TextStyle(
                  color: p.dangerText,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          child,
        ],
      ),
    );
  }
}

/// One missing OS permission item inside [PermissionReadinessCard].
class PermissionReadinessItem {
  const PermissionReadinessItem({
    required this.title,
    this.detail,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String? detail;
  final String actionLabel;
  final VoidCallback onAction;
}

/// Unified yellow readiness banner consolidating missing Rest & alerts OS
/// permissions so multiple warnings do not stack duplicate boxes.
class PermissionReadinessCard extends StatelessWidget {
  const PermissionReadinessCard({
    super.key,
    required this.items,
  });

  final List<PermissionReadinessItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassPanel(
        borderColor: p.warningText.withValues(alpha: 0.45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Divider(color: p.glassBorder, height: 1),
                const SizedBox(height: AppSpacing.sm),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 2),
                    child: Icon(Icons.notifications_active_outlined, color: p.warningText, size: 20),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          items[i].title,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 14.5,
                          ),
                        ),
                        if (items[i].detail != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            items[i].detail!,
                            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: p.warningText,
                  ),
                  onPressed: items[i].onAction,
                  child: Text(
                    items[i].actionLabel,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
