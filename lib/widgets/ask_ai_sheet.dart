import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/ai_routine_prompt.dart';
import '../services/routine_share.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// Plan with AI's "Copy & paste" (was "Ask your AI", owner 12 Oct): any
/// chat AI plans the routines ([AiRoutinePrompt]) and its answer is pasted
/// back, which [onAnswer] opens Add a shared routine on (it shows them
/// before adding). Free: no account, no key, nothing sent from here. For
/// anyone without backup on, and any chat AI without connectors.
class AskAiPanel extends StatefulWidget {
  const AskAiPanel({super.key, required this.onAnswer});

  /// The AI's whole answer, once it holds a plan the app reads.
  final ValueChanged<String> onAnswer;

  @override
  State<AskAiPanel> createState() => _AskAiPanelState();
}

class _AskAiPanelState extends State<AskAiPanel> {
  bool _copied = false;
  String? _error;

  Future<void> _copy() async {
    final routines = context.read<RoutineStore>();
    final prompt = AiRoutinePrompt.build(
      library: context.read<LibraryStore>().all,
      unit: context.read<SettingsController>().unit,
      level: context.read<TrainingProfile>().level,
      inRoutines: {
        for (final r in routines.routines)
          for (final i in routines.itemsFor(r.id)) i.exerciseId,
      },
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;
    setState(() {
      _copied = true;
      _error = null;
    });
    showSnack(context, tr('Copied. Paste it into your AI chat.'));
  }

  /// Hands the answer to [AskAiPanel.onAnswer]. An answer with no plan in it stays here, with the
  /// steps on screen: the AI's first replies are usually its questions
  /// (the prompt asks it to ask first).
  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      setState(() => _error = tr('Nothing to paste. Copy the AI\'s whole answer first.'));
      return;
    }
    try {
      // Only reading it: Add a shared routine reads it again to add it.
      SharedRoutine.decodeAll(text);
    } on RoutineShareException catch (e) {
      setState(() => _error = e.noRoutine
          ? tr('That\'s not the plan yet. Answer the AI\'s questions there. When it writes your days in a '
               'code box, copy that whole answer.')
          : e.tooNew
              ? e.text
              : tr('The AI\'s plan has a mistake the app can\'t read. Ask it to write the code again, as the prompt shows.'));
      return;
    }
    widget.onAnswer(text);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget step(int n, String title, String detail) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.controlBorder)),
                child: Text('$n', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(detail, style: TextStyle(fontSize: 13, color: p.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Works with any chat AI, such as ChatGPT, Claude or Gemini. Nothing to sign up for.'), style: context.secondaryText),
        const SizedBox(height: AppSpacing.lg),
        step(1, tr('Copy the prompt'), tr('It tells the AI how to write days this app reads, and which exercises you have.')),
        step(2, tr('Paste it into your AI chat'), tr('Say what you want: your goal, days a week, equipment. It asks about anything missing.')),
        step(3, tr('When it writes the plan, copy its whole answer'),
            tr('Its first replies are usually questions. Come back with the one that has the days; you '
               'see every day before anything is added.')),
        GlassButton(
          label: _copied ? tr('Copy the prompt again') : tr('Copy the prompt'),
          icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
          expand: true,
          onPressed: _copy,
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.md),
          InlineError(_error!),
        ],
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: tr('Paste the answer'),
          icon: Icons.content_paste_rounded,
          onPressed: _paste,
        ),
      ],
    );
  }
}
