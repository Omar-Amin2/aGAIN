import 'dart:io';
import 'dart:ui';

import 'package:share_plus/share_plus.dart';

/// What the lifter did with the share sheet.
enum ShareOutcome {
  /// Picked a target: saved the file, sent it.
  shared,

  /// Closed the sheet without picking anything: nothing left the phone.
  dismissed,

  /// The platform can't tell (some Android targets): treated as shared,
  /// but said less firmly.
  unknown;

  static ShareOutcome of(ShareResultStatus status) => switch (status) {
        ShareResultStatus.success => shared,
        ShareResultStatus.dismissed => dismissed,
        ShareResultStatus.unavailable => unknown,
      };
}

/// Hands a file or text to the system share sheet. An interface, so tests
/// can record what would have been shared.
abstract class FileSharer {
  /// Shares [file]. On iPad the sheet points at [origin] (global
  /// coordinates), the control that opened it.
  Future<ShareOutcome> shareFile(File file,
      {required String mimeType, String? subject, Rect? origin});

  /// Shares [files] at once (a folder's routines), each of [mimeType].
  Future<ShareOutcome> shareFiles(List<File> files,
      {required String mimeType, String? subject, Rect? origin});

  /// Shares [text], e.g. a routine as a message for a chat app.
  Future<ShareOutcome> shareText(String text, {String? subject, Rect? origin});
}

/// The platform share sheet (`share_plus`).
class SystemFileSharer implements FileSharer {
  const SystemFileSharer();

  @override
  Future<ShareOutcome> shareFile(File file,
          {required String mimeType, String? subject, Rect? origin}) =>
      shareFiles([file], mimeType: mimeType, subject: subject, origin: origin);

  @override
  Future<ShareOutcome> shareFiles(List<File> files,
          {required String mimeType, String? subject, Rect? origin}) async =>
      ShareOutcome.of((await SharePlus.instance.share(ShareParams(
        files: [for (final f in files) XFile(f.path, mimeType: mimeType)],
        subject: subject,
        sharePositionOrigin: origin,
      )))
          .status);

  @override
  Future<ShareOutcome> shareText(String text, {String? subject, Rect? origin}) async =>
      ShareOutcome.of((await SharePlus.instance
              .share(ShareParams(text: text, subject: subject, sharePositionOrigin: origin)))
          .status);
}
