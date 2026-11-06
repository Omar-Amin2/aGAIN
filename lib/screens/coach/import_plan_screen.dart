import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_program.dart';
import '../../models/exercise.dart';
import '../../models/routine.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/document_picker.dart';
import '../../services/import/exercise_matcher.dart' show NewExerciseSpec;
import '../../services/routine_share.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/coach_controller.dart';
import '../../state/coach_send_memory.dart';
import '../../state/library_store.dart';
import '../../state/program_draft_store.dart';
import '../../state/routine_folders.dart';
import '../../state/routine_sections_store.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart' show InlineError;
import '../../widgets/glass.dart';
import '../program_editor_screen.dart';

/// Opens [ImportPlanScreen] for [target].
Future<void> openImportPlan(BuildContext context, SendTarget target) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ImportPlanScreen(target: target)));

/// Import a PDF (coach-4 T12): the coach picks a client's plan as a PDF, the
/// server reads it into days ([CoachApi.importPlan]), and the coach checks
/// them here: each exercise matched to the library, added as the coach's own,
/// or to check against the closest one. Open in the editor makes the days in
/// "For {client}" and opens the program editor's send mode on them. Nothing
/// is sent from here.
///
/// The server's answer is kept on the phone at once
/// ([CoachSendMemory.keepPendingImport]): an import is counted, so one read
/// before the app closed opens straight on its review.
class ImportPlanScreen extends StatefulWidget {
  const ImportPlanScreen({super.key, required this.target});

  final SendTarget target;

  @override
  State<ImportPlanScreen> createState() => _ImportPlanScreenState();
}

class _ImportPlanScreenState extends State<ImportPlanScreen> {
  late final CoachController _controller;

  /// The plan read, and each day against the library; null before.
  ImportedPlan? _plan;
  List<RoutineShareImport> _days = const [];

  bool _reading = false;
  bool _opening = false;
  String? _error;

  String get _linkId => widget.target.linkId;
  CoachSendMemory get _memory => context.read<SettingsController>().coachSent;

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
    if (_memory.pendingImport(_linkId) case final kept?) {
      try {
        _show(ImportedPlan.fromJson(kept));
      } on FormatException catch (e) {
        debugPrint('Kept import not read: $e');
        _memory.clearPendingImport(_linkId).catchError((Object e) => debugPrint('Kept import not cleared: $e'));
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _show(ImportedPlan plan) {
    final library = context.read<LibraryStore>().all;
    _plan = plan;
    _days = [for (final d in plan.days) RoutineShareImport.plan(d, library)];
  }

  /// Why [doc] can't be sent, checked here first so nothing is called (or
  /// counted) for it; null when it can.
  static CoachApiError? _refusal(PickedDocument doc) {
    final b = doc.bytes;
    final pdf = b.length >= 5 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46 && b[4] == 0x2D;
    if (!doc.name.toLowerCase().endsWith('.pdf') || !pdf) return CoachApiError.notAPdf;
    if (b.length > CoachApi.maxImportBytes) return CoachApiError.pdfTooLarge;
    return null;
  }

  Future<void> _choose() async {
    final PickedDocument? doc;
    try {
      doc = await context.read<DocumentPicker>().pickDocument();
    } catch (e) {
      debugPrint('Import PDF: $e');
      if (mounted) setState(() => _error = tr("Couldn't open that file. Try again."));
      return;
    }
    if (doc == null || !mounted) return;
    if (_refusal(doc) case final refused?) {
      setState(() => _error = messageFor(refused));
      return;
    }
    final memory = _memory;
    setState(() {
      _reading = true;
      _error = null;
    });
    final plan = await _controller.importPlan(doc.bytes);
    if (plan != null) {
      // Kept even when Back left meanwhile: the import is counted.
      try {
        await memory.keepPendingImport(_linkId, plan.toJson());
      } catch (e) {
        debugPrint('Import not kept: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (plan == null) {
        _error = messageFor(_controller.error ?? CoachApiError.server);
      } else {
        _show(plan);
      }
    });
  }

  /// Makes the days in the coach's "For {client}" folder, remembers them as
  /// the import being checked, and opens the editor's send mode on them. A
  /// failure takes back the days made, so nothing is half-imported, and
  /// keeps the answer to try again.
  Future<void> _open() async {
    final plan = _plan;
    if (plan == null || _opening) return;
    final library = context.read<LibraryStore>();
    final routines = context.read<RoutineStore>();
    final folders = RoutineFolders(routines, context.read<RoutineSectionsStore>());
    final memory = _memory;
    final nav = Navigator.of(context);
    setState(() {
      _opening = true;
      _error = null;
    });
    final created = <String, Future<Exercise>>{};
    // One of the coach's own by the name is used: addCustom refuses a second.
    Future<Exercise> create(NewExerciseSpec spec) =>
        created[spec.name.toLowerCase()] ??= switch (library.customNamed(spec.name)) {
          final mine? => Future.value(mine),
          null => library.addCustom(
            name: spec.name,
            muscleGroup: spec.muscleGroup,
            equipmentType: spec.equipment,
            tracking: spec.tracking,
          ),
        };
    final added = <Routine>[];
    try {
      // Last first: each new routine goes to the top, so they end up in order.
      for (final day in _days.reversed) {
        final (routine, items) = await day.build(create);
        await routines.addShared(routine, items);
        added.add(routine);
      }
      final ids = [for (final r in added.reversed) r.id];
      await folders.move(ids, clientFolderName(routines, widget.target.clientName));
      final name = clipProgramName(plan.name);
      await memory.keepImport(_linkId, name: name, daysPerWeek: plan.daysPerWeek, dayIds: ids);
      await memory.clearPendingImport(_linkId);
      // Left meanwhile: the plan tab's Continue checking opens them.
      if (!mounted) return;
      nav.pop();
      openProgramEditor(
        nav.context,
        sendTo: widget.target,
        draft: ProgramDraft(
          programId: null,
          name: name,
          days: ids,
          daysPerWeek: plan.daysPerWeek,
          made: ids,
          openedAs: '',
          savedAt: clock.now(),
        ),
      );
    } catch (e) {
      debugPrint('Imported days not made: $e');
      for (final r in added) {
        try {
          await routines.delete(r.id);
        } catch (e) {
          debugPrint('Imported day not taken back: $e');
        }
      }
      if (mounted) {
        setState(() {
          _opening = false;
          _error = tr("Couldn't add the routines. Try again.");
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => GlassScaffold(
        maxWidth: kFormMaxWidth,
        appBar: AppBar(title: Text(tr('Import a PDF'))),
        body: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
          children: _plan == null ? _choosing(context) : _review(context, _plan!),
        ),
      ),
    );
  }

  List<Widget> _choosing(BuildContext context) {
    final p = context.palette;
    return [
      Text(
        tr("Choose {0}'s plan as a PDF, up to 20 pages and 14 MB. You check every day before anything is sent.", [
          widget.target.clientName,
        ]),
        style: TextStyle(color: p.textSecondary),
      ),
      const SizedBox(height: AppSpacing.md),
      if (_reading) ...[
        const Center(child: CircularProgressIndicator.adaptive()),
        const SizedBox(height: AppSpacing.md),
        Text(tr('Reading the plan… this can take up to a minute.'), textAlign: TextAlign.center),
      ] else
        PrimaryButton(label: tr('Choose a PDF'), icon: Icons.picture_as_pdf_rounded, onPressed: _choose, wrap: true),
      if (_error case final error?) ...[const SizedBox(height: AppSpacing.md), InlineError(error)],
    ];
  }

  List<Widget> _review(BuildContext context, ImportedPlan plan) {
    final p = context.palette;
    final perWeek = plan.daysPerWeek;
    return [
      Text(plan.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      if (perWeek != null) Text(tr('{0} days a week', [perWeek]), style: TextStyle(color: p.textSecondary)),
      Text(tr('{0} of {1} imports used this month.', [plan.used, plan.allowance]), style: TextStyle(color: p.textSecondary)),
      for (final day in _days) ...[
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(day.routine.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              for (final e in day.exercises) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(e.exercise?.displayName ?? e.create.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(
                  e.exercise != null
                      ? tr('Matched')
                      : e.closest != null
                      ? tr('Check: closest is {0}', [e.closest!.displayName])
                      : tr('New: added as your own exercise'),
                  style: TextStyle(color: e.exercise != null ? p.accentText : p.textSecondary, fontSize: 13),
                ),
                Text(e.shared.describe(widget.target.unit), style: TextStyle(color: p.textSecondary)),
              ],
            ],
          ),
        ),
      ],
      if (_error case final error?) ...[const SizedBox(height: AppSpacing.md), InlineError(error)],
      const SizedBox(height: AppSpacing.lg),
      PrimaryButton(
        label: tr('Open in the editor'),
        icon: Icons.edit_note_rounded,
        loading: _opening,
        onPressed: _opening ? null : _open,
        wrap: true,
      ),
    ];
  }
}
