import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/csv.dart';
import 'backup/backup_archive.dart';
import 'backup/backup_format.dart';
import 'document_picker.dart';
import 'import/workout_csv_parser.dart';
import 'routine_share.dart';
import '../l10n/l10n.dart';

/// Why the platform couldn't hand a file over.
enum OpenedFileError {
  /// It couldn't be read (gone, or no permission).
  unreadable,

  /// Bigger than any backup can be ([BackupFormat.maxTotalBytes]).
  tooLarge,
}

/// A file another app opened in this one (P7): a `.wtroutine` or
/// `.wtbackup` tapped in Files, Drive, Mail or a chat app, or a Strong or
/// Hevy export shared to it (Android's `ACTION_VIEW` and `ACTION_SEND`
/// intent filters on `OpenFileActivity`; iOS's document types in
/// `Info.plist`). The platform copies it into the app's temporary folder
/// ([path]) under the name the other app gave it ([name]), or says why it
/// couldn't ([error]).
@immutable
class OpenedFile {
  const OpenedFile({required this.name, this.path, this.error})
      : assert(path != null || error != null);

  final String name;
  final String? path;
  final OpenedFileError? error;

  /// What the channel sends: `{name, path}` or `{name, error}`. Null for
  /// anything else.
  static OpenedFile? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final path = raw['path'];
    final error = switch (raw['error']) {
      'too_large' => OpenedFileError.tooLarge,
      null => null,
      _ => OpenedFileError.unreadable,
    };
    final named = name is String && name.trim().isNotEmpty ? name.trim() : null;
    if (error != null) return OpenedFile(name: named ?? tr('the file'), error: error);
    if (path is! String || path.isEmpty) return null;
    return OpenedFile(name: named ?? p.basename(path), path: path);
  }

  @override
  bool operator ==(Object other) =>
      other is OpenedFile && other.name == name && other.path == path && other.error == error;

  @override
  int get hashCode => Object.hash(name, path, error);

  @override
  String toString() => 'OpenedFile($name, ${path ?? error})';
}

/// The start of an opened file ([OpenedFiles.peek]): at most
/// [OpenedFileKind.sniffBytes] of it, and how big it is.
typedef OpenedFileHead = ({Uint8List bytes, int size});

/// What an opened file is, by its name and then its content (chat apps and
/// Drive often hand a file over without its name or with another one).
enum OpenedFileKind {
  /// A shared routine ([SharedRoutine]): the file, or the message as text.
  routine,

  /// A backup ([BackupFormat]).
  backup,

  /// A Strong, Hevy or own CSV export, told by its header
  /// ([WorkoutCsvParser.formatOf]), whatever its name: the import reads it.
  /// Another CSV (a bank's) is [other].
  workoutCsv,

  /// Anything else.
  other;

  /// The most of a file read to tell what it is, and the biggest a shared
  /// routine may be: one is a few kilobytes ([SharedRoutine.maxExercises]
  /// exercises at most), a message saved as text no more. Android lists
  /// the app for every zip and JSON file, so a large one that isn't ours is
  /// told by this much of it, never read whole.
  static const sniffBytes = 1024 * 1024;

  /// What a file named [name] is, from [head], its first bytes, and [size],
  /// its whole length (that of [head] when not given). A routine is told by
  /// its content only when [head] is the whole file.
  static OpenedFileKind of(String name, Uint8List head, {int? size}) {
    final ext = p.extension(name).toLowerCase();
    if (ext == SharedRoutine.extension) return routine;
    if (ext == BackupFormat.extension) return backup;
    if (BackupArchive.startsWithMarker(head)) return backup;
    final whole = (size ?? head.length) <= head.length && head.length <= sniffBytes;
    if (whole && _isRoutine(head)) return routine;
    if (_isWorkoutCsv(head)) return workoutCsv;
    return other;
  }

  /// Whether [head]'s first line is a workout export's header. Only that
  /// line is decoded: [head] may be a cut of a larger file.
  static bool _isWorkoutCsv(Uint8List head) {
    final text = utf8.decode(head.length > 4096 ? head.sublist(0, 4096) : head, allowMalformed: true);
    final end = text.indexOf('\n');
    final records = Csv.decode(end == -1 ? text : text.substring(0, end));
    return records.isNotEmpty && WorkoutCsvParser.formatOf(records.first) != null;
  }

  /// UTF-8 text that names the routine format, or holds the message's
  /// `wtr1:` line. Whether it reads is for "Add a shared routine" to say.
  static bool _isRoutine(Uint8List b) {
    final String text;
    try {
      text = utf8.decode(b);
    } on FormatException {
      return false;
    }
    return text.contains(SharedRoutine.format) || text.contains(SharedRoutine.textPrefix);
  }
}

/// Where opened files come from. An interface, so tests hand files over
/// without a platform.
abstract class OpenedFiles {
  /// The file the app was opened with, once (null when none). Also tells
  /// the platform the app is ready: from then on files opened while it runs
  /// come through [opened].
  Future<OpenedFile?> takeInitial();

  /// Files opened while the app runs.
  Stream<OpenedFile> get opened;

  /// [file]'s first [OpenedFileKind.sniffBytes] bytes (all of a smaller
  /// one) and its size: enough to tell what it is ([OpenedFileKind.of])
  /// before it is read whole. Throws a [FileSystemException] when it can't
  /// be read.
  Future<OpenedFileHead> peek(OpenedFile file);

  /// Reads [file] into memory and deletes the platform's copy. Throws a
  /// [FileSystemException] when it can't be read.
  Future<PickedDocument> read(OpenedFile file);

  /// Deletes the platform's copy of [file] without reading it (one that
  /// isn't a routine or a backup).
  Future<void> discard(OpenedFile file);
}

/// The platform's, through the `workout_tracker/open_file` method channel
/// (`MainActivity.kt`, `AppDelegate.swift`):
/// - Dart → platform `takeOpenedFile`: the file the app was opened with,
///   or null, once; the platform sends later files from then on.
/// - Platform → Dart `openFile`: a file opened while the app runs.
///
/// Each is `{name, path}` (a copy in the temporary folder, Dart's to delete
/// once read) or `{name, error: unreadable | too_large}`.
class PlatformOpenedFiles implements OpenedFiles {
  /// [channel] and [temporary] stand in for the platform's (tests).
  PlatformOpenedFiles({MethodChannel? channel, Future<Directory> Function()? temporary})
      : _channel = channel ?? PlatformOpenedFiles.channel,
        _temporary = temporary ?? getTemporaryDirectory;

  static const channel = MethodChannel('workout_tracker/open_file');
  static const takeMethod = 'takeOpenedFile';
  static const openMethod = 'openFile';

  final MethodChannel _channel;
  final Future<Directory> Function() _temporary;
  final _opened = StreamController<OpenedFile>.broadcast();
  bool _listening = false;

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != openMethod) throw MissingPluginException('No ${call.method}');
      final file = OpenedFile.fromChannel(call.arguments);
      if (file == null) {
        debugPrint('Opened file: unreadable message ${call.arguments}');
      } else {
        _opened.add(file);
      }
    });
  }

  @override
  Stream<OpenedFile> get opened {
    _listen();
    return _opened.stream;
  }

  @override
  Future<OpenedFile?> takeInitial() async {
    // The handler first: a file opened right after this call comes through
    // it.
    _listen();
    try {
      return OpenedFile.fromChannel(await _channel.invokeMethod<Object?>(takeMethod));
    } on MissingPluginException {
      // No channel on this platform (desktop, a test).
      return null;
    } catch (e) {
      debugPrint('Opened file: $e');
      return null;
    }
  }

  @override
  Future<OpenedFileHead> peek(OpenedFile file) async {
    final path = file.path;
    if (path == null) throw FileSystemException('Not handed over', file.name);
    final open = await File(path).open();
    try {
      final size = await open.length();
      return (bytes: await open.read(math.min(size, OpenedFileKind.sniffBytes)), size: size);
    } finally {
      await open.close();
    }
  }

  @override
  Future<PickedDocument> read(OpenedFile file) async {
    final path = file.path;
    if (path == null) throw FileSystemException('Not handed over', file.name);
    final bytes = await File(path).readAsBytes();
    await discard(file);
    return PickedDocument(name: file.name, bytes: bytes);
  }

  @override
  Future<void> discard(OpenedFile file) async {
    final path = file.path;
    if (path == null) return;
    try {
      // Only the platform's copy in the temporary folder, never a file of
      // the lifter's elsewhere.
      await SystemDocumentPicker.deleteTemporaryCopy(path, await _temporary());
    } catch (e) {
      debugPrint('Opened file copy not removed: $e');
    }
  }

  /// Stops listening (the app's run is over).
  Future<void> dispose() async {
    if (_listening) _channel.setMethodCallHandler(null);
    await _opened.close();
  }
}
