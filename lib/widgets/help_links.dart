import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_info.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';

/// Settings › Help & about's links out: the feedback form and the about
/// box with the credits and licences.
abstract final class HelpLinks {
  /// Opens a page in the browser (or the mail app); `url_launcher` unless a
  /// test says otherwise. Returns whether it opened.
  @visibleForTesting
  static Future<bool> Function(Uri url) openUrl = (u) => launchUrl(u, mode: LaunchMode.externalApplication);

  /// "Send feedback": the feedback form ([AppInfo.feedbackUrl]), or a
  /// snackbar when it can't open.
  static Future<void> sendFeedback(ScaffoldMessengerState messenger, Uri url) async {
    var opened = false;
    try {
      opened = await openUrl(url);
    } catch (e) {
      debugPrint('Feedback link: $e');
    }
    if (!opened) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Couldn\'t open the feedback form. Check your connection and try again.'))));
    }
  }

  /// The about box: the app's mark, the exercise data's credit, and the
  /// licences page.
  static void showAbout(BuildContext context) {
    AppInfo.registerLicenses();
    showAboutDialog(
      context: context,
      applicationName: AppInfo.name,
      applicationVersion: AppInfo.version,
      applicationIcon: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: Image.asset('assets/images/app_mark.png', width: 48, height: 48, excludeFromSemantics: true),
      ),
      children: [
        const SizedBox(height: AppSpacing.md),
        Text(AppInfo.exerciseDataCredit, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}
