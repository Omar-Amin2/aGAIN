import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/exercise.dart';

/// Exercise demo frames (start and end position) from free-exercise-db.
/// Each frame is downloaded once and kept in the app's documents folder, so
/// demos keep working offline afterwards.
class DemoService {
  DemoService(this._dir, [http.Client? client]) : _client = client ?? http.Client();

  static const baseUrl =
      'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/';
  static const folder = 'demos';

  final Directory _dir;
  final http.Client _client;
  final Map<String, Future<File?>> _inFlight = {};

  static Future<DemoService> init() async =>
      DemoService(Directory(p.join((await getApplicationDocumentsDirectory()).path, folder)));

  /// The folder the frames are kept in (kept out of iCloud backups).
  Directory get directory => _dir;

  /// Where a frame ([Exercise.demoImages] path) is downloaded from.
  static String urlFor(String path) => baseUrl + Uri.encodeFull(path);

  File _local(String path) => File(p.join(_dir.path, path));

  bool isCached(Exercise e) =>
      e.demoImages.isNotEmpty && e.demoImages.every((f) => _local(f).existsSync());

  /// Local files for the exercise's frames, downloading any that are
  /// missing. Returns null if a frame can't be fetched (e.g. offline).
  Future<List<File>?> frames(Exercise e) async {
    if (e.demoImages.isEmpty) return const [];
    final files = await Future.wait(e.demoImages.map(_fetch));
    return files.contains(null) ? null : files.cast<File>();
  }

  /// Best-effort background download, e.g. for every exercise in a routine
  /// so demos are ready in a gym with no signal.
  void prefetch(Iterable<Exercise> exercises) {
    for (final e in exercises) {
      for (final f in e.demoImages) {
        unawaited(_fetch(f));
      }
    }
  }

  Future<File?> _fetch(String path) {
    final file = _local(path);
    if (file.existsSync()) return Future.value(file);
    return _inFlight.putIfAbsent(path, () async {
      try {
        final res = await _client
            .get(Uri.parse(urlFor(path)))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) return null;
        await file.parent.create(recursive: true);
        // Write to a temp name first so a failed write never looks cached.
        final tmp = File('${file.path}.part');
        await tmp.writeAsBytes(res.bodyBytes, flush: true);
        await tmp.rename(file.path);
        return file;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(path);
      }
    });
  }
}
