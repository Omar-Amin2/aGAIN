import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_program.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/coach_programs.dart';
import '../../state/account_controller.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/coach_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../program_editor_screen.dart';
import 'import_plan_screen.dart';

/// "Push · 3 exercises": a day of a program, as the Plan and a template's
/// preview list it.
String programDayLine(String name, int exercises) => tr('{0} · {1}', [name, plural(exercises, 'exercise')]);

/// Sending a program to [target]: a new one made in the editor, one read from
/// a PDF ([ImportPlanScreen]), or one of the coach's templates, previewed
/// first.
Future<void> showSendProgramSheet(BuildContext context, SendTarget target) =>
    showGlassSheet<void>(context, builder: (_) => SendProgramSheet(target: target));

class SendProgramSheet extends StatefulWidget {
  const SendProgramSheet({super.key, required this.target});

  final SendTarget target;

  @override
  State<SendProgramSheet> createState() => _SendProgramSheetState();
}

class _SendProgramSheetState extends State<SendProgramSheet> {
  late final CoachController _controller;
  Stream<List<CoachTemplate>>? _templates;

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
    final coach = context.read<AccountController>().user?.uid;
    if (coach != null) _templates = context.read<CoachTemplates>().of(coach);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The editor opens over the Plan, which the sheet leaves.
  void _newProgram() {
    final nav = Navigator.of(context);
    nav.pop();
    openProgramEditor(nav.context, sendTo: widget.target);
  }

  /// Import a PDF opens over the Plan too.
  void _importPdf() {
    final nav = Navigator.of(context);
    nav.pop();
    openImportPlan(nav.context, widget.target);
  }

  Future<void> _preview(CoachTemplate t) async {
    final sent = await showGlassSheet<bool>(
      context,
      builder: (_) => _TemplatePreview(template: t, target: widget.target),
    );
    if (sent == true && mounted) Navigator.of(context).pop();
  }

  var _deleting = false;

  Future<void> _delete(CoachTemplate t) async {
    if (_deleting) return;
    _deleting = true;
    try {
      final sure = await confirmDialog(
        context,
        title: tr('Delete {0}?', [t.program.name]),
        message: tr('Clients who already have it keep it.'),
      );
      if (!sure || !mounted) return;
      await _controller.deleteTemplate(t.id);
    } finally {
      _deleting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final again = context.read<SettingsController>().coachSent.lastSent(widget.target.linkId) != null;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Send a program'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              PrimaryButton(
                label: again ? tr('Send a new version') : tr('New program'),
                icon: Icons.edit_note_rounded,
                onPressed: _newProgram,
                wrap: true,
              ),
              const SizedBox(height: AppSpacing.sm),
              GlassButton(
                label: tr('Import a PDF'),
                icon: Icons.picture_as_pdf_rounded,
                expand: true,
                onPressed: _importPdf,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(tr('From my templates'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: AppSpacing.sm),
              if (_controller.error case final e?) ...[
                InlineError(messageFor(e)),
                const SizedBox(height: AppSpacing.sm),
              ],
              StreamBuilder<List<CoachTemplate>>(
                stream: _templates,
                builder: (context, snap) {
                  final templates = snap.data;
                  // A failed watch says so rather than spinning on.
                  if (templates == null && snap.hasError) {
                    return Text(
                      tr("You're offline. Connect and try again."),
                      style: TextStyle(color: p.textSecondary),
                    );
                  }
                  if (templates == null) {
                    return const Padding(
                      padding: EdgeInsetsDirectional.symmetric(vertical: AppSpacing.lg),
                      child: Center(child: CircularProgressIndicator.adaptive()),
                    );
                  }
                  if (templates.isEmpty) {
                    return Text(
                      tr('No templates yet. Save one from the program editor.'),
                      style: TextStyle(color: p.textSecondary),
                    );
                  }
                  return Column(children: [for (final t in templates) _row(context, t)]);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, CoachTemplate t) {
    final p = context.palette;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => _preview(t),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.program.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    plural(t.program.days.length, 'day'),
                    style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ),
        ),
        PopupMenuButton<bool>(
          tooltip: tr('{0} options', [t.program.name]),
          icon: Icon(Icons.more_horiz_rounded, color: p.textSecondary),
          onSelected: (_) => _delete(t),
          itemBuilder: (_) => [PopupMenuItem<bool>(value: true, child: Text(tr('Delete')))],
        ),
      ],
    );
  }
}

/// A template's days, and Send to {client}. Closes with true once it is sent.
class _TemplatePreview extends StatefulWidget {
  const _TemplatePreview({required this.template, required this.target});

  final CoachTemplate template;
  final SendTarget target;

  @override
  State<_TemplatePreview> createState() => _TemplatePreviewState();
}

class _TemplatePreviewState extends State<_TemplatePreview> {
  late final CoachController _controller;

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final program = widget.template.program;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final memory = context.read<SettingsController>().coachSent;
    final linkId = widget.target.linkId;
    final id = await _controller.sendProgram(widget.target.clientUid, program);
    if (id == null) return;
    // A PDF import being checked for the client is done with, as after an
    // editor send.
    try {
      await memory.clearImport(linkId);
      await memory.clearPendingImport(linkId);
    } catch (e) {
      debugPrint('Import memory not cleared: $e');
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(tr('Sent {0} to {1}. It starts when they accept it.', [program.name, widget.target.clientName]))),
      );
    nav.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final program = widget.template.program;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(program.name, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              for (final d in program.days)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
                  child: Text(programDayLine(d.name, d.exercises.length), style: TextStyle(color: p.textSecondary)),
                ),
              const SizedBox(height: AppSpacing.md),
              if (_controller.error case final e?) ...[
                InlineError(messageFor(e)),
                const SizedBox(height: AppSpacing.md),
              ],
              PrimaryButton(
                label: tr('Send to {0}', [widget.target.clientName]),
                loading: _controller.busy,
                onPressed: _controller.busy ? null : _send,
                wrap: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
