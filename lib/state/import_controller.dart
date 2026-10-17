import 'package:flutter/foundation.dart';

import '../config/app_info.dart';
import '../db/repositories/import_repository.dart';
import '../models/exercise.dart';
import '../services/document_picker.dart';
import '../services/import/exercise_matcher.dart';
import '../services/import/import_service.dart';
import '../services/import/workout_csv_parser.dart';
import '../services/opened_files.dart';
import '../utils/units.dart';
import 'history_store.dart';
import 'library_store.dart';
import 'routine_store.dart';
import '../l10n/l10n.dart';

/// Where the import flow is.
enum ImportStage {
  /// Pick a file; earlier imports, with Undo.
  start,

  /// Parsing the file.
  reading,

  /// The file is read: units, exercise matches and routines to confirm.
  review,

  /// Writing, with progress and Stop.
  importing,

  /// The report, with Undo.
  done,
}

/// Which exercises the review list shows.
enum ImportFilter { all, check, create }

/// The import screen's state (`WorkoutImportScreen`): picking and reading
/// the file, the lifter's choices in the review, the import's progress and
/// its report, and Undo. One per visit to the screen.
class ImportController extends ChangeNotifier {
  ImportController({
    required ImportService service,
    required DocumentPicker picker,
    required LibraryStore library,
    required RoutineStore routines,
    required HistoryStore history,
    required WeightUnit defaultUnit,
    required int Function(Exercise? exercise) restFor,
    bool Function(String exerciseId)? inOpenWorkout,
  })  : _service = service,
        _inOpenWorkout = inOpenWorkout,
        _picker = picker,
        _library = library,
        _routines = routines,
        _history = history,
        _restFor = restFor,
        _weightUnit = defaultUnit;

  final ImportService _service;
  final DocumentPicker _picker;
  final LibraryStore _library;
  final RoutineStore _routines;
  final HistoryStore _history;
  final int Function(Exercise? exercise) _restFor;

  /// Whether an open workout (minimised, or one the app was closed on) has
  /// the exercise on its list (`LiveWorkout.holds`): Undo keeps such an
  /// exercise, which its card would otherwise log sets to in vain.
  final bool Function(String exerciseId)? _inOpenWorkout;

  ImportStage _stage = ImportStage.start;
  ImportStage get stage => _stage;

  /// Why the last file couldn't be read, for the start page.
  String? _error;
  String? get error => _error;

  /// The last file's dates couldn't be read (months in another language):
  /// the start page offers the steps to export it again in English.
  bool _datesNotEnglish = false;
  bool get datesNotEnglish => _datesNotEnglish;

  /// The last file is one the app opens elsewhere (a backup, a shared
  /// routine), told the way an opened file is ([OpenedFileKind]): the start
  /// page offers the way there.
  ({OpenedFileKind kind, PickedDocument doc})? _misfiled;
  ({OpenedFileKind kind, PickedDocument doc})? get misfiled => _misfiled;

  String? _fileName;
  String? get fileName => _fileName;

  ImportPreview? _preview;
  ImportPreview? get preview => _preview;

  final _choices = <String, ExerciseChoice>{};

  WeightUnit _weightUnit;

  /// The unit for weights the file gives none for.
  WeightUnit get weightUnit => _weightUnit;

  bool _createRoutines = true;
  bool get createRoutines => _createRoutines;

  ImportFilter _filter = ImportFilter.all;
  ImportFilter get filter => _filter;

  int _done = 0, _total = 0;
  int get done => _done;
  int get total => _total;
  ImportCancellation? _cancellation;
  bool get stopping => _cancellation?.isCancelled ?? false;

  ImportReport? _report;
  ImportReport? get report => _report;

  /// The matcher's guesses ([MatchStatus.check]) the last import took
  /// unlooked-at, each with the exercise it went to: the report lists them
  /// while Undo is a tap away.
  List<(ImportItem, Exercise?)> _guessed = const [];
  List<(ImportItem, Exercise?)> get guessed => _guessed;

  /// Whether the report's import has been undone.
  bool _undone = false;
  bool get undone => _undone;

  List<ImportBatchSummary> _batches = const [];
  List<ImportBatchSummary> get batches => _batches;

  bool _busy = false;

  /// An Undo is running.
  bool get busy => _busy;

  bool _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> loadBatches() async {
    _batches = await _service.batches();
    _changed();
  }

  /// Opens the system picker, then reads the file picked.
  Future<void> pickFile() async {
    final PickedDocument? picked;
    try {
      picked = await _picker.pickDocument();
    } catch (e) {
      debugPrint('Import: picker failed: $e');
      _error = tr('Couldn\'t open that file. Try again, or save it to your phone first.');
      _datesNotEnglish = false;
      _misfiled = null;
      _changed();
      return;
    }
    if (picked == null) return;
    await openFile(picked.name, picked.bytes);
  }

  /// Reads [bytes] (a file named [name]) and moves to the review.
  Future<void> openFile(String name, List<int> bytes) async {
    _fileName = name;
    _error = null;
    _datesNotEnglish = false;
    _misfiled = null;
    _stage = ImportStage.reading;
    _changed();
    try {
      final parsed = await _service.read(bytes);
      _preview = await _service.preview(parsed, _library.all);
      _choices.clear();
      _filter = ImportFilter.all;
      _stage = ImportStage.review;
    } on WorkoutCsvException catch (e) {
      // Worded here, in the app's language: the parser ran in an isolate.
      _error = switch (e.kind) {
        WorkoutCsvError.empty => tr('The file is empty.'),
        WorkoutCsvError.notAnExport => tr('This doesn\'t look like a Strong or Hevy export. In Strong or Hevy, export your workouts as a CSV file, then choose that file.'),
        WorkoutCsvError.badDate => tr('Couldn\'t read the date "{0}". Export the file again in English, then try again.', [e.badDate]),
      };
      _datesNotEnglish = e.datesNotEnglish;
      // Only once the parser has turned it away: a backup or a routine
      // chosen here by mistake is named, with where it opens.
      if (e.kind == WorkoutCsvError.notAnExport) {
        final doc = PickedDocument(name: name, bytes: bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
        switch (OpenedFileKind.of(name, doc.bytes)) {
          case OpenedFileKind.backup:
            _misfiled = (kind: OpenedFileKind.backup, doc: doc);
            _error = tr('This is an {0} backup, not a workout export.', [AppInfo.name]);
          case OpenedFileKind.routine:
            _misfiled = (kind: OpenedFileKind.routine, doc: doc);
            _error = tr('This is a shared routine, not a workout export.');
          case OpenedFileKind.workoutCsv || OpenedFileKind.other:
        }
      }
      _stage = ImportStage.start;
    } catch (e) {
      debugPrint('Import: reading $name failed: $e');
      _error = tr('Couldn\'t read that file. Check that it is a CSV export, then try again.');
      _stage = ImportStage.start;
    }
    _changed();
  }

  /// Back to the start page, forgetting the file.
  void reset() {
    _stage = ImportStage.start;
    _preview = null;
    _report = null;
    _undone = false;
    _choices.clear();
    _changed();
  }

  ExerciseChoice choiceFor(ImportItem item) => _choices[item.key] ?? item.proposed;

  /// The library exercise [item] goes to, or null when one is created.
  Exercise? targetOf(ImportItem item) => switch (choiceFor(item)) {
        UseExercise(:final exerciseId) => _library.find(exerciseId),
        CreateExercise() => null,
      };

  /// Whether the lifter changed what the matcher proposed.
  bool isChosen(ImportItem item) => _choices.containsKey(item.key);

  /// How many of the review's items the lifter picked a match for: what
  /// leaving the review would throw away.
  int get changedCount => _preview?.items.where(isChosen).length ?? 0;

  /// What the list shows for [item]: a choice the lifter made counts as
  /// matched.
  MatchStatus statusOf(ImportItem item) {
    final choice = _choices[item.key];
    if (choice == null) return item.match.status;
    return choice is CreateExercise ? MatchStatus.create : MatchStatus.matched;
  }

  void choose(ImportItem item, ExerciseChoice choice) {
    _choices[item.key] = choice;
    _changed();
  }

  int countOf(MatchStatus status) =>
      _preview?.items.where((i) => statusOf(i) == status).length ?? 0;

  List<ImportItem> get visibleItems {
    final items = _preview?.items ?? const <ImportItem>[];
    return switch (_filter) {
      ImportFilter.all => items,
      ImportFilter.check => [for (final i in items) if (statusOf(i) == MatchStatus.check) i],
      ImportFilter.create => [for (final i in items) if (statusOf(i) == MatchStatus.create) i],
    };
  }

  void setFilter(ImportFilter f) {
    _filter = f;
    _changed();
  }

  void setWeightUnit(WeightUnit unit) {
    _weightUnit = unit;
    _unitPicked = true;
    _changed();
  }

  bool _unitPicked = false;

  /// The phone's unit, read once the screen is open (before onboarding
  /// chose one): it replaces the default unless the lifter picked one.
  void suggestWeightUnit(WeightUnit unit) {
    if (_unitPicked || unit == _weightUnit) return;
    _weightUnit = unit;
    _changed();
  }

  void setCreateRoutines(bool value) {
    _createRoutines = value;
    _changed();
  }

  /// Writes the file. Progress is reported per chunk of
  /// [ImportService.chunkSize] workouts.
  Future<void> startImport() async {
    final preview = _preview;
    if (preview == null || _stage != ImportStage.review) return;
    _guessed = [
      for (final i in preview.items)
        if (statusOf(i) == MatchStatus.check) (i, targetOf(i)),
    ];
    _stage = ImportStage.importing;
    _done = 0;
    _total = preview.newWorkouts.length;
    _cancellation = ImportCancellation();
    _changed();
    try {
      _report = await _service.run(
        ImportPlan(
          preview: preview,
          choices: Map.of(_choices),
          weightUnit: _weightUnit,
          createRoutines: _createRoutines && preview.routines.isNotEmpty,
          fileName: _fileName,
        ),
        library: _library.byId,
        restFor: _restFor,
        cancellation: _cancellation,
        onProgress: (done, total) {
          _done = done;
          _total = total;
          _changed();
        },
      );
      _undone = false;
      _stage = ImportStage.done;
    } catch (e) {
      debugPrint('Import failed: $e');
      _error = tr('The import stopped with an error. What was imported before it is kept, and you can undo it below.');
      _datesNotEnglish = false;
      _stage = ImportStage.start;
    }
    _cancellation = null;
    await _reloadStores();
    await loadBatches();
  }

  /// Stops after the chunk being written.
  void stop() {
    _cancellation?.cancel();
    _changed();
  }

  /// Takes back the import [batchId]. Returns what it removed.
  Future<ImportUndoResult> undo(String batchId) async {
    _busy = true;
    _changed();
    try {
      final result = await _service.undo(batchId, keepExercise: _inOpenWorkout);
      if (_report?.batchId == batchId) _undone = true;
      await _reloadStores();
      await loadBatches();
      return result;
    } finally {
      _busy = false;
      _changed();
    }
  }

  Future<void> _reloadStores() =>
      Future.wait([_library.load(), _routines.load(), _history.load()]);
}
