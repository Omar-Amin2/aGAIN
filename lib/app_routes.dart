import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'models/coach_program.dart';
import 'models/program.dart';
import 'models/routine.dart';
import 'state/builder_draft_store.dart';
import 'state/program_draft_store.dart';
import 'utils/units.dart';
import 'widgets/custom_exercise_actions.dart' show ExerciseHolder;
import 'screens/body_screen.dart';
import 'screens/checkin_screen.dart';
import 'screens/coach/accept_coach_screen.dart';
import 'screens/coach/client_screen.dart';
import 'screens/coach/client_workout_screen.dart';
import 'screens/coach/clients_screen.dart';
import 'screens/coach/coach_checkin_screen.dart';
import 'screens/coach/coach_program_screen.dart';
import 'screens/coach/my_coach_screen.dart';
import 'screens/exercise_detail_screen.dart';
import 'screens/exercise_library_screen.dart';
import 'screens/form_check_screen.dart';
import 'screens/nutrition_screen.dart';
import 'screens/onboarding/onboarding_question_page.dart';
import 'screens/onboarding/plan_preview_page.dart';
import 'screens/profile_screen.dart';
import 'screens/program_editor_screen.dart';
import 'screens/program_picker_screen.dart';
import 'screens/progress_photos_screen.dart';
import 'screens/routine_builder_screen.dart';
import 'screens/settings/gym_settings_page.dart';
import 'screens/settings_screen.dart';
import 'screens/tips_screen.dart';
import 'screens/training_settings_screen.dart';
import 'screens/workout_summary_screen.dart';
import 'widgets/adaptive.dart';
import 'widgets/route_guard.dart';

/// The app's named routes (`MaterialApp.routes`). A route's arguments are
/// a `Map` passed to `pushNamed` and read back with
/// `ModalRoute.of(context)!.settings.arguments`:
///
/// | Route | Arguments | Returns |
/// |---|---|---|
/// | [home] | none | |
/// | [onboardingQuestion] | `{'index': int, 'answers': Map<String, Object>}` | |
/// | [onboardingPlan] | `{'answers': Map<String, Object>}` | |
/// | [programs] | `{'level': ExperienceLevel?, 'days': int?, 'equipment': EquipmentAccess?}` | `ProgramTemplate?` |
/// | [settings] | none | |
/// | [trainingSettings] | `{'focus': Feature?}` (the switch to scroll to and mark) | |
/// | [library] | `{'pickMode': bool, 'alreadyAdded': Set<String>, 'added': Set<String>, 'holder': ExerciseHolder, 'single': bool?, 'title': String?, 'action': String?}` | `List<Exercise>` in pick mode |
/// | [exerciseDetail] | `{'exerciseId': String, 'tab': ExerciseDetailTab?, 'holder': ExerciseHolder?}` | |
/// | [routineBuilder] | `{'routine': Routine?, 'name': String?, 'draft': BuilderDraft?, 'unit': WeightUnit?}` (no routine for a new one, which is called `name` until named; `draft`, the work kept when the app left it; `unit`, the weights' unit when not Settings', a coach's client's) | |
/// | [programEditor] | `{'program': Program?, 'draft': ProgramDraft?, 'sendTo': SendTarget?}` (none for a new one; `draft`, the work kept when the app left it; `sendTo`, a coach's client the program is made for and sent to) | |
/// | [progressPhotos] | none | |
/// | [body] | `{'kind': MeasurementKind?}` (the chart to open on; body weight by default) | |
/// | [nutrition] | `{'onboarding': bool?}` (onboarding's optional last step) | |
/// | [workoutSummary] | `{'sessionId': String, 'plan': SessionPlan?}` | |
/// | [acceptCoach] | `{'code': String}` (a scanned or typed invite code) | |
/// | [clients] | none | |
/// | [coachClient] | `{'linkId': String, 'tab': String?}` (the coach's link to the client; `'checkins'` opens on that tab) | |
/// | [coachCheckin] | `{'linkId': String, 'checkinId': String}` (a client's check-in, beside the one before it) | |
/// | [coachWorkout] | `{'linkId': String, 'sessionId': String}` (a workout of the coach's client) | |
/// | [coachProgram] | `{'id': String}` (a program a coach sent this account) | |
/// | [checkin] | `{'requestId': String}` (a check-in a coach asked this account for) | |
///
/// A route that needs an account, Back up & sync or the coach switch is
/// wrapped with [guarded], so it shows the way to meet the need (or pops, for
/// the coach switch) instead of a screen that can't work.
///
/// Callers use the typed helpers next to each screen ([openRoutineBuilder],
/// [openProgramEditor],
/// [pickExercises], [openTrainingSettings], [pickProgram], [openBodyScreen],
/// [openNutrition],
/// [openExerciseDetail], [openClient],
/// [WorkoutSummaryScreen.arguments], `startOnboarding`) rather than
/// building the maps themselves. The onboarding pages read their own
/// arguments from the route. The workout screen isn't
/// named: it is handed its controller ([adaptiveFullscreenRoute]). The
/// summary replaces it (`pushReplacementNamed`), and its Done pops back to
/// [home].
///
/// The account, Pro and free-promise screens (`/account`, `/pro`,
/// `/promise`), Back up and restore, Recently deleted and the import are
/// pushed as page routes by their own `push`/`route()` helpers, which hand
/// them a controller or arguments, so they aren't in [table].
abstract final class AppRoutes {
  static const home = '/';
  static const onboardingQuestion = '/onboarding/question';
  static const onboardingPlan = '/onboarding/plan';
  static const programs = '/programs';
  static const settings = '/settings';
  static const trainingSettings = '/settings/training';
  static const gymSettings = '/settings/gyms';
  static const tips = '/settings/tips';
  static const library = '/library';

  /// An exercise's records, history and how-to (hevy-reference H18,
  /// logging.md §18.2).
  static const exerciseDetail = '/exercise';
  static const formCheck = '/form-check';
  static const routineBuilder = '/routine-builder';
  static const programEditor = '/program-editor';

  static const progressPhotos = '/progress-photos';

  /// Measures: body weight and the tape measurements (logging.md §16.2).
  static const body = '/body';

  /// Daily calorie and macro targets from the body profile (owner, 13 Oct).
  static const nutrition = '/nutrition';
  static const workoutSummary = WorkoutSummaryScreen.routeName;

  /// Photo, name and contact details a linked coach or client sees (spec §4).
  static const profile = '/profile';

  /// The lifter's coach (Settings › Account › Coach): who it is, what they see, End.
  static const myCoach = '/coach/mine';

  /// Accepting a coach's invite; `{'code': String}`, a scanned or typed code.
  static const acceptCoach = '/coach/accept';
  static const clients = '/coach/clients';

  /// One client's page on the coach's phone ([openClient]): behind a
  /// [ClientLinkGate], so a link that ends lands back on [clients].
  static const coachClient = '/coach/client';

  /// One check-in a client sent the coach, from the client's Check-ins tab.
  static const coachCheckin = '/coach/checkin';

  /// One workout of a client ([openClientWorkout]), behind the same
  /// [ClientLinkGate]; a push about it opens this.
  static const coachWorkout = '/coach/workout';

  /// A program a coach sent the lifter, to preview and start; Home's and
  /// Coach's "sent you" card opens it (and plan 3's notification).
  static const coachProgram = '/coach/program';

  /// The client's answer to a check-in their coach asked for; Home's and
  /// Coach's "wants your check-in" card opens it (and plan 4's notification).
  static const checkin = '/checkin';

  static final Map<String, WidgetBuilder> table = {
    home: (_) => const AppGate(),
    // Each page reads its question and the answers so far from the route.
    onboardingQuestion: (_) => const OnboardingQuestionPage(),
    onboardingPlan: (_) => const PlanPreviewPage(),
    programs: (context) => ProgramPickerScreen.fromArguments(_arguments(context)),
    settings: (_) => const SettingsScreen(),
    trainingSettings: (context) =>
        TrainingSettingsScreen(focus: focusFrom(_arguments(context)['focus'])),
    gymSettings: (_) => const GymSettingsScreen(),
    tips: (_) => const TipsScreen(),
    library: (context) {
      final args = _arguments(context);
      return ExerciseLibraryScreen(
        pickMode: args['pickMode'] as bool? ?? false,
        alreadyAdded: {...?(args['alreadyAdded'] as Iterable<Object?>?)?.cast<String>()},
        added: {...?(args['added'] as Iterable<Object?>?)?.cast<String>()},
        holder: args['holder'] as ExerciseHolder?,
        single: args['single'] as bool? ?? false,
        title: args['title'] as String?,
        action: args['action'] as String?,
      );
    },
    exerciseDetail: (context) => ExerciseDetailScreen.fromArguments(_arguments(context)),
    formCheck: (context) => FormCheckScreen.fromArguments(_arguments(context)),
    // The builder reads its routine once, in initState, so it gets it here
    // rather than looking the arguments up itself.
    routineBuilder: (context) {
      final args = _arguments(context);
      return RoutineBuilderScreen(
          routine: args['routine'] as Routine?,
          suggestedName: args['name'] as String?,
          draft: args['draft'] as BuilderDraft?,
          unit: args['unit'] as WeightUnit?);
    },
    // As the builder: the editor reads its program once, in initState.
    // In send mode it is coach-only: behind the same guard as Clients, so
    // it leaves when Coach goes off (spec §14).
    programEditor: (context) {
      final args = _arguments(context);
      final sendTo = args['sendTo'] as SendTarget?;
      Widget editor(BuildContext _) => ProgramEditorScreen(
          program: args['program'] as Program?,
          draft: args['draft'] as ProgramDraft?,
          sendTo: sendTo);
      return sendTo == null
          ? editor(context)
          : guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coaching}, editor);
    },
    progressPhotos: (_) => const ProgressPhotosScreen(),
    body: (context) => BodyScreen.fromArguments(_arguments(context)),
    nutrition: (context) => NutritionScreen.fromArguments(_arguments(context)),
    // The screen reads its arguments itself, once, when it opens.
    workoutSummary: (_) => const WorkoutSummaryScreen(),
    profile: (_) => guarded({RouteNeed.signedIn}, (_) => const ProfileScreen()),
    myCoach: (_) => guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coach}, (_) => const MyCoachScreen()),
    clients: (_) => guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coaching}, (_) => const ClientsScreen()),
    coachClient: (context) {
      final args = _arguments(context);
      final linkId = args['linkId'] as String? ?? '';
      final tab = args['tab'] as String?;
      return guarded(
        {RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coaching},
        (_) => ClientLinkGate(linkId: linkId, builder: (_, client) => ClientScreen(client: client, tab: tab)),
      );
    },
    coachWorkout: (context) {
      final args = _arguments(context);
      final linkId = args['linkId'] as String? ?? '';
      final sessionId = args['sessionId'] as String? ?? '';
      return guarded(
        {RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coaching},
        (_) => ClientLinkGate(
          linkId: linkId,
          builder: (_, c) => ClientWorkoutScreen(clientUid: c.link.clientUid, sessionId: sessionId),
        ),
      );
    },
    coachCheckin: (context) {
      final args = _arguments(context);
      final linkId = args['linkId'] as String? ?? '';
      final checkinId = args['checkinId'] as String? ?? '';
      return guarded(
        {RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coaching},
        (_) => ClientLinkGate(
          linkId: linkId,
          builder: (_, c) => CoachCheckinScreen(client: c, checkinId: checkinId),
        ),
      );
    },
    coachProgram: (context) {
      final id = _arguments(context)['id'] as String? ?? '';
      return guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coach}, (_) => CoachProgramScreen(id: id));
    },
    checkin: (context) {
      final id = _arguments(context)['requestId'] as String? ?? '';
      return guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coach}, (_) => CheckinScreen(requestId: id));
    },
    acceptCoach: (context) {
      final code = _arguments(context)['code'] as String? ?? '';
      return guarded({RouteNeed.signedIn, RouteNeed.backupOn, RouteNeed.coach}, (_) => AcceptCoachScreen(code: code));
    },
  };

  /// [builder] behind a [RouteGuard] for [needs].
  static Widget guarded(Set<RouteNeed> needs, WidgetBuilder builder) =>
      RouteGuard(needs: needs, builder: builder);

  static Map<Object?, Object?> _arguments(BuildContext context) =>
      ModalRoute.of(context)!.settings.arguments as Map<Object?, Object?>? ?? const {};

  /// Any other name lands on Home. At launch it is Home; pushed from inside
  /// the app, it goes back to the Home underneath instead of stacking a
  /// second copy of the tabs.
  static Route<void> unknown(RouteSettings settings) {
    debugPrint('Unknown route ${settings.name}: back to Home');
    return PageRouteBuilder<void>(
      settings: settings,
      // Over the tabs, the frame before it pops shows them, not a blank.
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => const _BackToHome(),
    );
  }
}

class _BackToHome extends StatefulWidget {
  const _BackToHome();

  @override
  State<_BackToHome> createState() => _BackToHomeState();
}

class _BackToHomeState extends State<_BackToHome> {
  bool _first = true;
  bool _leaving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _first = ModalRoute.of(context)?.isFirst ?? true;
    if (!_first && !_leaving) {
      _leaving = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      });
    }
  }

  @override
  Widget build(BuildContext context) => _first ? const AppGate() : const SizedBox.shrink();
}

/// A full-screen page that slides up over the tabs: a [CupertinoPageRoute]
/// on iOS, a [MaterialPageRoute] elsewhere. The workout screen opens in one,
/// with its controller passed to its constructor.
Route<T> adaptiveFullscreenRoute<T>({required WidgetBuilder builder}) => AppPlatform.isIOS
    ? CupertinoPageRoute<T>(fullscreenDialog: true, builder: builder)
    : MaterialPageRoute<T>(fullscreenDialog: true, builder: builder);
