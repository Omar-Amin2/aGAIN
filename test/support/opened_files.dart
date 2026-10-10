// Files "another app" opens in this one (P7, `OpenedFiles`), without a
// platform: the one the app was opened with, and ones opened while it runs.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/opened_files.dart';

class FakeOpenedFiles implements OpenedFiles {
  /// [initial] is the file the app was opened with ([at] makes one).
  FakeOpenedFiles({this.initial});

  /// What [takeInitial] answers, once.
  OpenedFile? initial;

  /// Each handed-over file's bytes, by path.
  final contents = <String, Uint8List>{};

  /// When set, reading any file throws this.
  Object? readError;

  /// How often the app asked for the file it was opened with.
  int takes = 0;

  /// The files the app read whole, in order.
  final reads = <OpenedFile>[];

  /// The files the app looked at the start of, in order.
  final peeks = <OpenedFile>[];

  /// The files whose copies were deleted unread, in order.
  final discarded = <OpenedFile>[];

  /// Sizes to report instead of a file's own length, by path: a large file
  /// without holding one.
  final sizes = <String, int>{};

  final _opened = StreamController<OpenedFile>.broadcast();

  /// A file named [name] holding [bytes], handed over (not opened yet).
  OpenedFile at(String name, List<int> bytes) {
    final path = '/tmp/opened_files/${contents.length}/$name';
    contents[path] = Uint8List.fromList(bytes);
    return OpenedFile(name: name, path: path);
  }

  /// Opens [file] while the app runs, as `openFile` from the platform does.
  void open(OpenedFile file) => _opened.add(file);

  @override
  Future<OpenedFile?> takeInitial() async {
    takes++;
    final file = initial;
    initial = null;
    return file;
  }

  @override
  Stream<OpenedFile> get opened => _opened.stream;

  @override
  Future<OpenedFileHead> peek(OpenedFile file) async {
    peeks.add(file);
    if (readError != null) throw readError!;
    final bytes = contents[file.path];
    if (bytes == null) throw FileSystemException('Gone', file.path);
    final head = bytes.length > OpenedFileKind.sniffBytes
        ? Uint8List.sublistView(bytes, 0, OpenedFileKind.sniffBytes)
        : bytes;
    return (bytes: head, size: sizes[file.path] ?? bytes.length);
  }

  @override
  Future<void> discard(OpenedFile file) async => discarded.add(file);

  @override
  Future<PickedDocument> read(OpenedFile file) async {
    reads.add(file);
    if (readError != null) throw readError!;
    final bytes = contents[file.path];
    if (bytes == null) throw FileSystemException('Gone', file.path);
    return PickedDocument(name: file.name, bytes: bytes);
  }
}
