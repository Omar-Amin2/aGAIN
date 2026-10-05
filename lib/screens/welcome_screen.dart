import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/glass.dart';
import 'auth_screen.dart';

/// Screen 1: first-run landing.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  void _openAuth(BuildContext context, AuthMode mode) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => AuthScreen(initialMode: mode)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return GlassScaffold(
      body: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight - AppSpacing.xl * 2),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Spacer(),
                  const BarbellHero(height: 96),
                  const SizedBox(height: AppSpacing.xl),
                  Text('Workout\nTracker',
                      style: AppType.title(64, color: p.textPrimary)
                          .copyWith(height: 0.92)),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Plan routines, log every set in a tap, and see your '
                    'strength climb.',
                    style: t.bodyLarge?.copyWith(color: p.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.xxl),
                  const GlassPanel(
                    child: Column(
                      children: [
                        _Feature(PlateColors.red, 'Build routines',
                            'Set target sets, reps and weight for every exercise.'),
                        SizedBox(height: AppSpacing.lg),
                        _Feature(PlateColors.blue, 'Log fast',
                            'Sets are pre-filled, and a rest timer runs between them.'),
                        SizedBox(height: AppSpacing.lg),
                        _Feature(PlateColors.yellow, 'See progress',
                            'Weight lifted, personal records and estimated one-rep max.'),
                      ],
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(height: AppSpacing.xl),
                  PrimaryButton(
                    label: 'Get started',
                    onPressed: () => _openAuth(context, AuthMode.signUp),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextButton(
                    onPressed: () => _openAuth(context, AuthMode.signIn),
                    child: Text('I already have an account',
                        style: TextStyle(color: p.textSecondary)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature(this.color, this.title, this.body);
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A plate seen edge-on.
        Container(
          width: 8,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 2),
              Text(body, style: TextStyle(color: p.textSecondary, fontSize: 14)),
            ],
          ),
        ),
      ],
    );
  }
}
