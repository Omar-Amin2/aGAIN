import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/main_shell.dart';
import 'screens/welcome_screen.dart';
import 'state/settings_controller.dart';
import 'state/training_profile.dart';
import 'theme/app_palette.dart';
import 'theme/app_theme.dart';
import 'theme/backdrop.dart';
import 'widgets/keyboard_dismiss.dart';
import 'widgets/orientation_policy.dart';

class WorkoutTrackerApp extends StatelessWidget {
  const WorkoutTrackerApp({super.key});

  /// The largest text the app follows the system to.
  static const maxTextScale = 2.0;

  @override
  Widget build(BuildContext context) {
    // Only what the theme is built from: typing a name in Settings mustn't
    // rebuild the whole app.
    final palette = context.select<SettingsController, AppPalette>((s) => s.palette);
    final backdrop = context.select<SettingsController, BackdropStyle>((s) => s.backdrop);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Edge-to-edge: the app draws behind both system bars on Android.
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: MaterialApp(
        title: 'Workout Tracker',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(palette, backdrop: backdrop),
        home: const AppGate(),
        // Honour the user's text size up to 200% (roadmap P3 item 12);
        // layouts are tested there on a 360 × 640 phone.
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: WorkoutTrackerApp.maxTextScale,
          child: OrientationPolicy(child: KeyboardDismissScope(child: child!)),
        ),
      ),
    );
  }
}

/// The main tabs once the lifter is past Welcome; Welcome before that. No
/// account is needed for either.
class AppGate extends StatelessWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context) {
    final onboarded = context.select<TrainingProfile, bool>((t) => t.isOnboarded);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: onboarded
          ? const MainShell(key: ValueKey('shell'))
          : const WelcomeScreen(key: ValueKey('welcome')),
    );
  }
}
