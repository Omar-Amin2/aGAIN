import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/bundled_demos.dart';
import '../models/exercise.dart';

/// Exercise demo frames (start and end position) from free-exercise-db.
///
/// The starter programs' frames ship with the app ([kBundledDemoFrames], in
/// `assets/demos/`, made by `tool/demos/bundle_demos.py`), so a beginner's
/// first workout shows them with no signal. Any other frame is downloaded
/// once and kept in the app's documents folder, so demos keep working
/// offline afterwards.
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

  /// Where the app bundles frame [path] when it is one of
  /// [kBundledDemoFrames]: `Barbell_Squat/0.jpg` is
  /// `assets/demos/Barbell_Squat_0.webp` (asset folders don't include their
  /// subfolders, so the path is flattened).
  static String assetFor(String path) {
    final dot = path.lastIndexOf('.');
    final stem = dot > path.lastIndexOf('/') ? path.substring(0, dot) : path;
    return 'assets/demos/${stem.replaceAll('/', '_')}.webp';
  }

  static bool _bundled(String path) => kBundledDemoFrames.contains(path);

  /// The asset names of [e]'s frames when the app ships all of them; null
  /// otherwise (they are downloaded instead).
  List<String>? bundledAssets(Exercise e) {
    if (e.demoImages.isEmpty || !e.demoImages.every(_bundled)) return null;
    return [for (final f in e.demoImages) assetFor(f)];
  }

  File _local(String path) => File(p.join(_dir.path, path));

  bool _onPhone(String path) => _bundled(path) || _local(path).existsSync();

  /// Whether every frame of [e] is on the phone: bundled, or downloaded.
  bool isCached(Exercise e) => e.demoImages.isNotEmpty && e.demoImages.every(_onPhone);

  /// The frames of [exercises] that would have to be downloaded: neither
  /// bundled nor downloaded yet.
  Set<String> missingFrames(Iterable<Exercise> exercises) => {
        for (final e in exercises)
          for (final f in e.demoImages)
            if (!_onPhone(f)) f,
      };

  /// Local files for the exercise's frames, downloading any that are
  /// missing. Returns null if a frame can't be fetched (e.g. offline).
  Future<List<File>?> frames(Exercise e) async {
    if (e.demoImages.isEmpty) return const [];
    final files = await Future.wait(e.demoImages.map(_fetch));
    return files.contains(null) ? null : files.cast<File>();
  }

  /// Best-effort background download, e.g. for every exercise in a routine
  /// so demos are ready in a gym with no signal. Bundled frames are skipped.
  /// Completes when every download has finished or failed; callers that
  /// don't show progress needn't wait.
  Future<void> prefetch(Iterable<Exercise> exercises) => Future.wait([
        for (final f in missingFrames(exercises)) _fetch(f),
      ]);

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
