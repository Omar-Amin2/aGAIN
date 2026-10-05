import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/main_shell.dart';
import 'screens/welcome_screen.dart';
import 'state/auth_controller.dart';
import 'state/settings_controller.dart';
import 'theme/app_theme.dart';
import 'widgets/keyboard_dismiss.dart';
import 'widgets/orientation_policy.dart';

class WorkoutTrackerApp extends StatelessWidget {
  const WorkoutTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final palette = settings.palette;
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
        theme: buildAppTheme(palette, backdrop: settings.backdrop),
        home: const AuthGate(),
        // Honour the user's text size, but cap it where layouts would break.
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: OrientationPolicy(child: KeyboardDismissScope(child: child!)),
        ),
      ),
    );
  }
}

/// Signed in -> main tabs; otherwise the Welcome landing screen.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final status = context.select<AuthController, AuthStatus>((a) => a.status);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: switch (status) {
        AuthStatus.signedIn => const MainShell(key: ValueKey('shell')),
        _ => const WelcomeScreen(key: ValueKey('welcome')),
      },
    );
  }
}
