import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/l10n.dart';

/// Opens a hosted legal page (`LegalLinks`) in the browser. When nothing
/// can open it, a snackbar gives the address instead. [open] replaces the
/// browser in tests.
Future<void> openLegalPage(BuildContext context, Uri url, {Future<bool> Function(Uri url)? open}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  var ok = false;
  try {
    ok = await (open ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication))(url);
  } catch (_) {
    ok = false;
  }
  if (!ok) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Open {0}{1} in your browser.', [url.host, url.path]))));
  }
}
