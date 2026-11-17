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
import 'state/account_return.dart';
import 'state/training_profile.dart';
import 'theme/app_palette.dart';
import 'theme/app_theme.dart';
import 'theme/backdrop.dart';
import 'widgets/invite_links.dart';
import 'widgets/keyboard_dismiss.dart';
import 'widgets/live_activity_links.dart';
import 'widgets/opened_file_handler.dart';
import 'widgets/orientation_policy.dart';
import 'widgets/push_links.dart';
import 'widgets/update_prompt.dart';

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
    // Until Pro goes on sale every look is free (ProController.proLooksUsable).
    final hasPro = context.select<ProController, bool>((p) => p.proLooksUsable);
    // A look being tried on in Settings shows as is (SettingsController.preview).
    final previewId = context.select<SettingsController, String?>((s) => s.previewPalette?.id);
    final previewBackdrop = context.select<SettingsController, BackdropStyle?>((s) => s.previewBackdrop);
    final presetId = previewId ??
        AppPalettes.forPro(context.select<SettingsController, String>((s) => s.palette.id), hasPro: hasPro);
    final backdrop = previewBackdrop ??
        context.select<SettingsController, BackdropStyle>((s) => s.backdrop).forPro(hasPro: hasPro);
    final themeMode = context.select<SettingsController, ThemeMode>((s) => s.themeMode);
    // The language shown (Settings › Language, or the phone's): a change
    // flips the locale in place and every screen reads its strings again
    // ([_Relocalize]), so the lifter stays where they are (F17: keyed by the
    // language, the app was built again and Settings closed back to Home).
    // "Phone" on an English phone is the same English: nothing changes.
    final locale = context.select<SettingsController, Locale>((_) => L10n.locale);
    final app = MaterialApp(
      locale: locale,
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
    return _Relocalize(locale: locale, child: app);
  }
}

/// Reads every string again when the language changes: each widget under
/// it builds once more, in the same frame, so the pages open, the tab, the
/// scroll positions and any open sheet all stay, now in the new language
/// (Localizations and Directionality flip with the app's locale). A State
/// that kept a string from its initState keeps it; the Arabic audits read
/// the screens after a switch for that.
class _Relocalize extends StatefulWidget {
  const _Relocalize({required this.locale, required this.child});

  final Locale locale;
  final Widget child;

  @override
  State<_Relocalize> createState() => _RelocalizeState();
}

class _RelocalizeState extends State<_Relocalize> {
  @override
  void didUpdateWidget(_Relocalize old) {
    super.didUpdateWidget(old);
    if (old.locale == widget.locale) return;
    // As hot reload does. Allowed mid-build: they are all below the app
    // being built now.
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The main tabs once the lifter is past Welcome; Welcome before that. No
/// account is needed for either.
///
/// Welcome's "Get started" opens onboarding's questions over it. An app
/// closed mid-way through them opens on question 1 again, its answers
/// gone (roadmap §4.11).
///
/// A routine or backup opened from another app is opened from here
/// ([OpenedFileHandler]), and so is the workout whose iOS lock-screen card
/// was tapped ([LiveActivityLinks]), and the screen a coach push's tap is for
/// ([PushLinks]), and a coach's invite link ([InviteLinks]): the first route lives as long as the app does.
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
    // However onboarding ended (a plan, Skip, an account), Welcome back's
    // state goes with it.
    if (onboarded && !context.read<AccountReturn>().isClear) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<AccountReturn>().clear();
      });
    }
    // The update modal sits over everything, Welcome too (a required update).
    return UpdatePrompter(
      child: LiveActivityLinks(
        child: PushLinks(
          child: InviteLinks(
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
          ),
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
