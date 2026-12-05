import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import 'settings_primitives.dart';
import '../l10n/l10n.dart';

/// Plain-language consent for cloud backup (Egypt PDPL and GDPR basics,
/// money.md §3.9): what is stored, where, by whom (the processors: Google
/// Firebase for the backup, RevenueCat and the stores for purchases), what
/// it is never used for, and how to erase it. Workout data is treated as possibly
/// health-related, so it needs an explicit tick; body measurements get a
/// separate switch that is off by default.
///
/// This is the versioned text (`CloudConsent.currentVersion`): a change in
/// substance bumps the version, which asks everyone again, once per
/// account. Version 2 names every body measurement under the switch. The
/// privacy policy (docs/legal/privacy.md) says the same in full, and
/// [onOpenPrivacyPolicy] links it.
///
/// With [agreed] null the agreement is already on file, and only the
/// summary and the body-data switch show (the signed-in view).
class CloudConsentPanel extends StatelessWidget {
  const CloudConsentPanel({
    super.key,
    required this.bodyData,
    required this.onBodyDataChanged,
    this.agreed,
    this.onAgreedChanged,
    this.errorText,
    this.onOpenPrivacyPolicy,
    this.agreementKey,
    this.agreementFocus,
    this.collapseDetails = false,
  });

  final bool? agreed;
  final ValueChanged<bool>? onAgreedChanged;
  final bool bodyData;

  /// Null disables the switch (e.g. until the main agreement is ticked).
  final ValueChanged<bool>? onBodyDataChanged;

  /// Shown under the checkbox, e.g. when the user tried to sign in first.
  final String? errorText;

  /// Opens the hosted privacy policy; null hides the link.
  final VoidCallback? onOpenPrivacyPolicy;

  /// On the agreement's row, so a screen can scroll the box itself into
  /// view: the paragraphs above it are taller than the screen at large text.
  final Key? agreementKey;

  /// The box's focus, which a screen moves to it after scrolling there.
  final FocusNode? agreementFocus;

  /// Puts the four legal/storage points behind a collapsed
  /// [SettingsDisclosurePanel] below the consent controls, so the sign-up
  /// screen stays focused on authentication.
  final bool collapseDetails;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final agreed = this.agreed;
    final controls = <Widget>[
      if (agreed != null) ...[
        CheckboxListTile.adaptive(
          key: agreementKey,
          focusNode: agreementFocus,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          // P2's checkbox colours (the theme's), spelled out: the
          // adaptive box is a CupertinoCheckbox on iOS, which doesn't
          // read the theme. The yellow is 1.6:1 on chalk.
          activeColor: p.selectionEdge,
          checkColor: p.brightness == Brightness.dark ? p.base : Colors.white,
          value: agreed,
          onChanged: onAgreedChanged == null ? null : (v) => onAgreedChanged!(v ?? false),
          title: Text(
            tr('I agree to back up my workout data'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            tr('Workout data can count as health data, so we ask first.'),
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
        ),
        if (errorText != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(errorText!, style: TextStyle(color: p.dangerText)),
            ),
          ),
      ],
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        activeTrackColor: p.success,
        value: bodyData,
        onChanged: onBodyDataChanged,
        title: Text(tr('Include body measurements')),
        subtitle: Text(
          tr('Height, body weight, body fat and tape measurements. Off unless you turn it on.'),
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
      ),
    ];

    final panel = GlassPanel(
      // The list tiles paint their ink on this, not on the glass fill.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!collapseDetails) ...[
              _ConsentPoints(onOpenPrivacyPolicy: onOpenPrivacyPolicy),
              if (onOpenPrivacyPolicy == null) const SizedBox(height: AppSpacing.sm),
              Divider(color: p.glassBorder),
            ],
            ...controls,
          ],
        ),
      ),
    );

    if (!collapseDetails) return panel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        panel,
        const SizedBox(height: AppSpacing.md),
        SettingsDisclosurePanel(
          title: tr("What's backed up & privacy"),
          child: _ConsentPoints(onOpenPrivacyPolicy: onOpenPrivacyPolicy),
        ),
      ],
    );
  }
}

class _ConsentPoints extends StatelessWidget {
  const _ConsentPoints({required this.onOpenPrivacyPolicy});
  final VoidCallback? onOpenPrivacyPolicy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _Point(
        icon: Icons.fitness_center_rounded,
        text: tr(
          'Backup stores your workouts and sets, routines and programs, custom exercises, your notes and settings on exercises, and goals, plus your name, your email and a random id for each phone.',
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      _Point(
        icon: Icons.public_rounded,
        text: tr(
          'It is kept by Google Firebase on servers in the EU. Everything also stays on this phone and works offline.',
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      _Point(
        icon: Icons.receipt_long_outlined,
        text: tr(
          'If you buy Pro, Google Play or the App Store and RevenueCat (in the US) handle the purchase. They see the purchase and an account number, never your workouts.',
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      _Point(
        icon: Icons.shield_outlined,
        text: tr(
          'Your data is never sold or used for ads. Turn backup off or delete your account on this screen at any time to erase the cloud copy.',
        ),
      ),
      if (onOpenPrivacyPolicy != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: onOpenPrivacyPolicy,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(tr('Read the privacy policy')),
          ),
        ),
    ],
  );
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Icon(icon, size: 20, color: p.accentLarge),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(text, style: TextStyle(color: p.textPrimary, height: 1.35)),
        ),
      ],
    );
  }
}
