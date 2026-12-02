import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/legal_links.dart';
import '../l10n/l10n.dart';
import '../screens/account_screen.dart';
import '../state/account_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'cloud_consent_panel.dart';
import 'common.dart';
import 'glass.dart';
import 'legal_link.dart';
import 'photo_backup_tile.dart';
import 'settings_primitives.dart';
import 'sync_widgets.dart';

/// Withdraws the backup consent: sync stops and the cloud copy is erased;
/// the sign-in and the phone's workouts stay (money.md §3.9).
Future<void> withdrawCloudBackup(BuildContext context) async {
  final account = context.read<AccountController>();
  final messenger = ScaffoldMessenger.of(context);
  final ok = await confirmDialog(
    context,
    title: tr('Turn off backup?'),
    message: tr(
      'Your cloud backup is erased and this phone stops syncing. Your workouts stay on this phone, and you stay signed in.',
    ),
    confirmLabel: tr('Turn off and erase'),
  );
  if (!ok) return;
  if (await account.withdrawConsent()) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(tr('Backup is off and the cloud copy is erased.'))),
      );
  }
}

/// Signed-in cloud backup section extracted from `AccountScreen` so Account and
/// Backup & data can compose and evolve independently.
class CloudBackupPanel extends StatelessWidget {
  const CloudBackupPanel({
    super.key,
    this.showWithdrawButton = true,
    this.openUrl,
    this.collapseAgreedConsent = false,
  });

  final bool showWithdrawButton;
  final Future<bool> Function(Uri url)? openUrl;
  final bool collapseAgreedConsent;

  Future<void> _finishErase(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (await account.finishCloudErase()) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('The cloud copy is erased.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = context.watch<AccountController>();
    final sync = maybeSync(context);
    final busy = account.isBusy;
    final withdrawing = account.busy == AccountTask.withdraw;
    final asks = !account.hasConsent && !account.cloudErasePending && !account.deletePending && !withdrawing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sync != null) ...[
          const SyncSheetsWatcher(),
          if (account.backupEnabled || sync.status == BackupStatus.needsChoice) ...[
            const SyncStatusPanel(),
            const SizedBox(height: AppSpacing.md),
          ],
          const DuplicatesPanel(padding: EdgeInsetsDirectional.only(bottom: AppSpacing.md)),
        ],
        if (account.deletePending && !showWithdrawButton) ...[
          _DeletePendingBanner(
            onKeep: busy ? null : () => account.keepAccount(),
            onFinish: busy ? null : () => AccountScreen.push(context),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        CloudConsentSection(
          account: account,
          sync: sync,
          asks: asks,
          openUrl: openUrl,
          collapseAgreedConsent: collapseAgreedConsent,
        ),
        if (account.cloudErasePending && !withdrawing)
          _PendingErase(onErase: busy ? null : () => _finishErase(context)),
        if (account.error != null) _CloudErrorText(account.error!),
        if (withdrawing)
          CloudErasingIndicator(count: account.erasedDocuments)
        else if (showWithdrawButton && account.hasConsent)
          Center(
            child: TextButton(
              onPressed: busy ? null : () => withdrawCloudBackup(context),
              style: TextButton.styleFrom(
                foregroundColor: p.dangerText,
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                tr('Turn off backup and erase the cloud copy'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
    );
  }
}

/// The signed-in view's agreement: [_ConsentNeeded] while backup waits for
/// it ([asks]), and the consent/body/photo panels.
class CloudConsentSection extends StatefulWidget {
  const CloudConsentSection({
    super.key,
    required this.account,
    required this.sync,
    required this.asks,
    this.openUrl,
    this.collapseAgreedConsent = false,
  });

  final AccountController account;
  final SyncController? sync;
  final bool asks;
  final Future<bool> Function(Uri url)? openUrl;
  final bool collapseAgreedConsent;

  @override
  State<CloudConsentSection> createState() => _CloudConsentSectionState();
}

class _CloudConsentSectionState extends State<CloudConsentSection> {
  final _agreement = GlobalKey();
  final _agreementFocus = FocusNode();

  @override
  void dispose() {
    _agreementFocus.dispose();
    super.dispose();
  }

  Future<void> _showAgreement() async {
    final target = _agreement.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
    );
    if (mounted) _agreementFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final sync = widget.sync;
    final busy = account.isBusy;
    final p = context.palette;
    final hasPhotos = maybePhotoBackup(context) != null;
    void openPrivacy() => openLegalPage(
          context,
          LegalLinks.privacyPolicy,
          open: widget.openUrl,
        );
    final consentPanel = CloudConsentPanel(
      agreed: account.hasConsent ? null : false,
      onAgreedChanged: busy
          ? null
          : (v) {
              if (v) {
                account.recordConsent(
                  bodyData: false,
                  beforeAccountKnown: switch (sync?.consentCheck) {
                    ConsentCheck.checking || ConsentCheck.failed => true,
                    _ => false,
                  },
                );
              }
            },
      bodyData: account.hasConsent && (account.consent?.includesBodyData ?? false),
      onBodyDataChanged: busy || !account.hasConsent ? null : account.setBodyDataConsent,
      onOpenPrivacyPolicy: openPrivacy,
      agreementKey: _agreement,
      agreementFocus: _agreementFocus,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asks) ...[
          _ConsentNeeded(
            outdated: account.consentOutdated,
            check: sync?.consentCheck ?? ConsentCheck.idle,
            onRetry: sync?.recheckConsent,
            onShowAgreement: _showAgreement,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (widget.collapseAgreedConsent && account.hasConsent) ...[
          GlassPanel(
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: p.success,
                    value: account.consent?.includesBodyData ?? false,
                    onChanged: busy ? null : account.setBodyDataConsent,
                    title: Text(
                      tr('Include body measurements'),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                    ),
                    subtitle: Text(
                      tr('Height, body weight, body fat and tape measurements. Off unless you turn it on.'),
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                  ),
                  if (hasPhotos) ...[
                    Divider(color: p.glassBorder, height: 1),
                    const PhotoBackupTile.embedded(),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SettingsDisclosurePanel(
            title: tr("What's backed up & privacy"),
            child: _ConsentSummary(onOpenPrivacyPolicy: openPrivacy),
          ),
        ] else ...[
          consentPanel,
          if (account.hasConsent) ...[
            const SizedBox(height: AppSpacing.md),
            const PhotoBackupTile.panel(),
          ],
        ],
      ],
    );
  }
}

class _ConsentNeeded extends StatelessWidget {
  const _ConsentNeeded({
    required this.outdated,
    required this.check,
    this.onRetry,
    this.onShowAgreement,
  });

  final bool outdated;
  final ConsentCheck check;
  final Future<void> Function()? onRetry;
  final VoidCallback? onShowAgreement;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (title, body) = switch (check) {
      ConsentCheck.checking => (
        tr('Checking your backup agreement…'),
        tr('If you agreed on another phone, backup turns on by itself.'),
      ),
      _ when outdated => (
        tr('We\'ve updated what backup covers'),
        tr('Read the points below and tick the box to keep backing up. Until then, nothing new goes up and your workouts stay on this phone.'),
      ),
      ConsentCheck.failed => (
        tr('Backup is off'),
        tr('We couldn\'t check whether you agreed on another phone. Tick the box below, or try again when you\'re online.'),
      ),
      _ => (tr('Backup is off'), tr('Tick the box below to back up this phone\'s workouts to your account.')),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (check == ConsentCheck.checking)
                  SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2.4,
                      valueColor: AlwaysStoppedAnimation(p.accent),
                    ),
                  )
                else
                  Icon(Icons.cloud_off_rounded, color: p.textSecondary, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(body, style: TextStyle(color: p.textSecondary, height: 1.35)),
                    ],
                  ),
                ),
              ],
            ),
            if (check != ConsentCheck.checking)
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (check == ConsentCheck.failed && onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Try again')),
                    ),
                  if (onShowAgreement != null)
                    TextButton(
                      onPressed: onShowAgreement,
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Review and agree')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _CloudErrorText extends StatelessWidget {
  const _CloudErrorText(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(top: AppSpacing.md),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.dangerText, height: 1.3),
          ),
        ),
      );
}

/// "Erasing your cloud backup…", with the running count.
class CloudErasingIndicator extends StatelessWidget {
  const CloudErasingIndicator({super.key, required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Semantics(
          liveRegion: true,
          child: Column(
            children: [
              const CircularProgressIndicator.adaptive(),
              const SizedBox(height: AppSpacing.sm),
              Text(
                count == 0
                    ? tr('Erasing your cloud backup…')
                    : tr('Erasing your cloud backup… {0} items', [NumberFormat.decimalPattern().format(count)]),
                textAlign: TextAlign.center,
                style: TextStyle(color: context.palette.textSecondary),
              ),
            ],
          ),
        ),
      );
}

class _PendingErase extends StatelessWidget {
  const _PendingErase({required this.onErase});
  final VoidCallback? onErase;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: AppSpacing.md),
      child: GlassPanel(
        child: Row(
          children: [
            Icon(Icons.cloud_queue_rounded, color: p.textSecondary, size: 20),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                tr('Backup is off, but the cloud copy isn\'t erased yet.'),
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
            ),
            TextButton(
              onPressed: onErase,
              style: TextButton.styleFrom(
                foregroundColor: p.dangerText,
                minimumSize: const Size(48, 48),
              ),
              child: Text(tr('Erase now')),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeletePendingBanner extends StatelessWidget {
  const _DeletePendingBanner({required this.onKeep, required this.onFinish});
  final VoidCallback? onKeep;
  final VoidCallback? onFinish;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      liveRegion: true,
      child: GlassPanel(
        borderColor: p.dangerText.withValues(alpha: 0.45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: p.dangerText, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    tr('Your cloud backup was erased, but your account still exists. Finish deleting it, or keep it and back up this phone again.'),
                    style: TextStyle(color: p.textPrimary, height: 1.35),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                TextButton(
                  onPressed: onKeep,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Keep my account')),
                ),
                TextButton(
                  onPressed: onFinish,
                  style: TextButton.styleFrom(
                    foregroundColor: p.dangerText,
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(
                    tr('Finish deleting'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsentSummary extends StatelessWidget {
  const _ConsentSummary({required this.onOpenPrivacyPolicy});
  final VoidCallback onOpenPrivacyPolicy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget point(IconData icon, String text) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: p.accent),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: Text(text, style: TextStyle(color: p.textPrimary, height: 1.35))),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        point(
          Icons.fitness_center_rounded,
          tr('Backup stores your workouts and sets, routines and programs, custom exercises, your notes and settings on exercises, and goals, plus your name, your email and a random id for each phone.'),
        ),
        const SizedBox(height: AppSpacing.md),
        point(
          Icons.public_rounded,
          tr('It is kept by Google Firebase on servers in the EU. Everything also stays on this phone and works offline.'),
        ),
        const SizedBox(height: AppSpacing.md),
        point(
          Icons.receipt_long_outlined,
          tr('If you buy Pro, Google Play or the App Store and RevenueCat (in the US) handle the purchase. They see the purchase and an account number, never your workouts.'),
        ),
        const SizedBox(height: AppSpacing.md),
        point(
          Icons.shield_outlined,
          tr('Your data is never sold or used for ads. Turn backup off or delete your account on this screen at any time to erase the cloud copy.'),
        ),
        const SizedBox(height: AppSpacing.xs),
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
}
