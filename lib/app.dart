import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'app_routes.dart';
import 'config/app_info.dart';
import 'l10n/l10n.dart';
import 'screens/main_shell.dart';
import 'screens/onboarding/onboarding_frame.dart';
import 'screens/welcome_screen.dart';
import 'state/pro_controller.dart';
import 'state/settings_controller.dart';
import 'state/training_profile.dart';
import 'theme/app_palette.dart';
import 'theme/app_theme.dart';
import 'theme/backdrop.dart';
import 'widgets/keyboard_dismiss.dart';
import 'widgets/live_activity_links.dart';
import 'widgets/opened_file_handler.dart';
import 'widgets/orientation_policy.dart';

class WorkoutTrackerApp extends StatelessWidget {
  const WorkoutTrackerApp({super.key});

  /// The largest text the app follows the system to.
  static const maxTextScale = 2.0;

  @override
  Widget build(BuildContext context) {
    // Only what the theme is built from: typing a name in Settings mustn't
    // rebuild the whole app.
    // A Pro look shows with Pro; without it, Competition, and the choice is
    // kept for when Pro comes back (roadmap §5.1, "When Pro ends").
    final hasPro = context.select<ProController, bool>((p) => p.isPro);
    final presetId = AppPalettes.forPro(
        context.select<SettingsController, String>((s) => s.palette.id), hasPro: hasPro);
    final backdrop = context.select<SettingsController, BackdropStyle>((s) => s.backdrop);
    final themeMode = context.select<SettingsController, ThemeMode>((s) => s.themeMode);
    // Its key is the language: switching it builds every screen again, so
    // each string is read in the new one (Settings › Language).
    final language = context.select<SettingsController, AppLanguage>((s) => s.language);
    return MaterialApp(
      key: ValueKey(language),
      locale: L10n.locale,
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: AppInfo.name,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(AppPalettes.resolve(presetId, Brightness.light), backdrop: backdrop),
      darkTheme: buildAppTheme(AppPalettes.resolve(presetId, Brightness.dark), backdrop: backdrop),
      themeMode: themeMode,
      // Named routes (`app_routes.dart`); '/' is AppGate.
      initialRoute: AppRoutes.home,
      routes: AppRoutes.table,
      onUnknownRoute: AppRoutes.unknown,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        // Here, under the theme, "System" is already resolved to light or
        // dark, so the status bar icons match what is drawn under them.
        value: appOverlayStyle(Theme.of(context).brightness),
        // Honour the user's text size up to 200% (roadmap P3 item 12);
        // layouts are tested there on a 360 × 640 phone.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: WorkoutTrackerApp.maxTextScale,
          child: OrientationPolicy(child: KeyboardDismissScope(child: child!)),
        ),
      ),
    );
  }
}

/// The main tabs once the lifter is past Welcome; Welcome before that. No
/// account is needed for either.
///
/// Welcome's "Start training" opens onboarding's questions over it. An app
/// closed mid-way through them opens on question 1 again, its answers
/// gone (roadmap §4.11).
///
/// A routine or backup opened from another app is opened from here
/// ([OpenedFileHandler]), and so is the workout whose iOS lock-screen card
/// was tapped ([LiveActivityLinks]): the first route lives as long as the
/// app does.
class AppGate extends StatefulWidget {
  const AppGate({super.key});

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  @override
  void initState() {
    super.initState();
    final training = context.read<TrainingProfile>();
    // Once a run: a language switch rebuilds this gate (F225).
    if (training.resumeChecked) return;
    training.resumeChecked = true;
    if (training.isOnboarded || !training.onboardingStarted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || context.read<TrainingProfile>().isOnboarded) return;
      if (ModalRoute.of(context)?.isCurrent ?? false) startOnboarding(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final onboarded = context.select<TrainingProfile, bool>((t) => t.isOnboarded);
    return LiveActivityLinks(
      child: OpenedFileHandler(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: _HeroesWhileShown(animation: animation, child: child),
          ),
          child: onboarded
              ? const MainShell(key: ValueKey('shell'))
              : const WelcomeScreen(key: ValueKey('welcome')),
        ),
      ),
    );
  }
}

/// [child]'s heroes while it is shown or coming in, not while it fades out.
/// During the swap both screens' scaffolds show the app's snack bar, each in
/// a Hero with the same tag; a route popping at that moment (Back up and
/// restore after a restore from Welcome, which ends onboarding) would fly
/// both.
class _HeroesWhileShown extends AnimatedWidget {
  const _HeroesWhileShown({required Animation<double> animation, required this.child})
      : super(listenable: animation);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final status = (listenable as Animation<double>).status;
    return HeroMode(
      enabled: status != AnimationStatus.reverse && status != AnimationStatus.dismissed,
      child: child,
    );
  }
}
