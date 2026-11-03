import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../models/public_profile.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';

/// How to reach someone who shares a profile (spec §4): WhatsApp, a call and
/// Instagram, each only when the profile has it. Each opens the phone's own
/// app; the numbers and the handle are never typed out here, so there is
/// nothing to read left to right.
class ContactButtons extends StatelessWidget {
  const ContactButtons(this.profile, {super.key});

  final PublicProfile profile;

  /// `https://wa.me/<digits>`: WhatsApp wants the number without its `+`.
  static Uri? whatsappUri(String? e164) {
    final digits = (e164 ?? '').replaceAll(RegExp(r'\D'), '');
    return digits.isEmpty ? null : Uri.parse('https://wa.me/$digits');
  }

  static Uri? phoneUri(String? e164) => (e164 ?? '').isEmpty ? null : Uri(scheme: 'tel', path: e164);

  static Uri? instagramUri(String? handle) {
    final h = (handle ?? '').replaceFirst(RegExp(r'^@'), '');
    return h.isEmpty ? null : Uri.parse('https://instagram.com/$h');
  }

  Future<void> _open(BuildContext context, Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      ok = false;
    }
    if (!ok) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr("Couldn't open that. Try again."))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = <(String, IconData, Uri)>[
      if (whatsappUri(profile.whatsapp) case final u?) (tr('WhatsApp'), Icons.chat_outlined, u),
      if (phoneUri(profile.phone) case final u?) (tr('Call'), Icons.call_outlined, u),
      if (instagramUri(profile.instagram) case final u?) (tr('Instagram'), Icons.alternate_email_rounded, u),
    ];
    if (entries.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final (label, icon, uri) in entries)
          GlassButton(label: label, icon: icon, onPressed: () => _open(context, uri)),
      ],
    );
  }
}
