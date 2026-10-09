/// Whether this build writes sets and routine targets without reps: a
/// hold's time, a run's distance (schema v6, logging.md §14).
///
/// Off until P8's tracking UI lands. History's set rows and set editor,
/// the routine builder and the workout screen still show and take reps ×
/// weight only, so a 0-rep row would read "0 × 0 kg" there, and a routine
/// holding a timed item couldn't be saved in the builder or logged. While
/// it is off:
/// - the importer keeps a set without reps in its workout's notes, exactly
///   as v5 wrote it (so turning this on later lets a re-import of the file
///   add those sets, `ImportPreview.updates`), and offers no such re-import;
/// - a routine built from a file's frequent titles or by Save as routine
///   plans by reps only, as v5 did;
/// - a shared routine (`.wtroutine`) with a timed or distance target asks
///   for an update instead of being added.
///
/// The data layer handles such rows either way: the schema, the models,
/// CSV export, backups and the repositories store and read them, and their
/// tests run with this on. The chunk that builds the tracking UI turns it
/// on, together with the import screen's copy for it and an Undo for a
/// re-import that only adds sets (`docs/plan/decisions.md`, P8 data,
/// review fixes).
///
/// A variable rather than a constant only so tests can run both ways
/// (reset it in a tearDown); nothing in the app assigns it.
abstract final class TimedSets {
  static bool enabled = false;
}
