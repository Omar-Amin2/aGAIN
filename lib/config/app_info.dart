import 'package:flutter/foundation.dart';

/// The app's name and credits, in one place. Renaming the app is
/// [name] here plus the launcher labels in the platform folders.
abstract final class AppInfo {
  static const name = 'Workout Tracker';

  /// `version` in pubspec.yaml (a test keeps them equal). Sync reports it in
  /// each phone's health document (`meta/device_*`), so the sync-health
  /// report (tool/sync_health) can tell versions apart.
  static const version = '1.0.0+1';

  /// Where the bundled exercise library and its demo frames come from.
  static const exerciseDataCredit =
      'Exercise library and demo images: free-exercise-db by yuhonas '
      '(github.com/yuhonas/free-exercise-db), dedicated to the public domain '
      'under The Unlicense.';

  /// Where "Send feedback" (the drawer) goes: the closed test's opt-in
  /// feedback form (roadmap §2's P7 row; a Google Form, manual-steps.md),
  /// given at build time with `--dart-define=FEEDBACK_URL=https://…` (or a
  /// `mailto:` address). Null while there is none: the row isn't shown
  /// rather than going nowhere.
  static Uri? get feedbackUrl => debugFeedbackUrl ?? parseFeedbackUrl(_feedbackUrl);

  static const _feedbackUrl = String.fromEnvironment('FEEDBACK_URL');

  /// Stands in for the build's [feedbackUrl] (tests).
  @visibleForTesting
  static Uri? debugFeedbackUrl;

  /// [raw] as a feedback address: an `https` page or a `mailto:` address,
  /// else null.
  static Uri? parseFeedbackUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return null;
    if (uri.scheme == 'https' && uri.host.isNotEmpty) return uri;
    if (uri.scheme == 'mailto' && uri.path.contains('@')) return uri;
    return null;
  }

  static bool _licensesAdded = false;

  /// Adds free-exercise-db to the licence page next to the packages'
  /// licences. Safe to call more than once.
  static void registerLicenses() {
    if (_licensesAdded) return;
    _licensesAdded = true;
    LicenseRegistry.addLicense(() async* {
      yield const LicenseEntryWithLineBreaks(['free-exercise-db'], _unlicense);
    });
  }

  static const _unlicense = '''
This is free and unencumbered software released into the public domain.

Anyone is free to copy, modify, publish, use, compile, sell, or distribute this software, either in source code form or as a compiled binary, for any purpose, commercial or non-commercial, and by any means.

In jurisdictions that recognize copyright laws, the author or authors of this software dedicate any and all copyright interest in the software to the public domain. We make this dedication for the benefit of the public at large and to the detriment of our heirs and successors. We intend this dedication to be an overt act of relinquishment in perpetuity of all present and future rights to this software under copyright law.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

For more information, please refer to <https://unlicense.org>''';
}
