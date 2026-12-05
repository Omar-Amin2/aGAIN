/// Onboarding's questions as data (roadmap §4.5, the Lab 2 quiz pattern):
/// `OnboardingQuestionPage` renders entry `index` with `...map` over its
/// answers, and the plan page reads the answers back by each question's
/// `'id'`.
///
/// Each question has an `'id'` (the answers map's key), a `'title'`, a
/// `'detail'` line under it, a `'kind'` (how it is drawn: `'cards'` option
/// cards, `'chips'` choice chips, `'grid'` a grid of option cards) and its
/// `'answers'`, each a `'label'`, an optional `'detail'` and the `'value'`
/// stored.
library;

/// The answers map's key for each question.
abstract final class OnboardingKeys {
  static const level = 'level';
  static const days = 'days';
  static const equipment = 'equipment';
}

/// The questions, in order. Q1's `'advanced'` skips Q2 and Q3 (an
/// experienced lifter runs their own plan).
const onboardingQuestions = <Map<String, Object>>[
  {
    'id': OnboardingKeys.level,
    'title': 'How much have you lifted before?',
    'detail': 'So the app shows you the right amount.',
    'kind': 'cards',
    'answers': <Map<String, Object>>[
      {
        'label': "I'm new",
        'detail': 'Under 6 months, or no fixed plan',
        'value': 'beginner',
      },
      {
        'label': "I've got the basics",
        'detail': 'I follow a routine and know the main lifts',
        'value': 'intermediate',
      },
      {
        'label': "I'm experienced",
        'detail': '2+ years, I run my own programs',
        'value': 'advanced',
      },
    ],
  },
  {
    'id': OnboardingKeys.days,
    'title': 'How many days a week can you train?',
    'detail': 'This becomes your weekly goal.',
    'kind': 'chips',
    'answers': <Map<String, Object>>[
      {'label': '2', 'value': 2},
      {'label': '3', 'value': 3},
      {'label': '4', 'value': 4},
      {'label': '5', 'value': 5},
      {'label': '6', 'value': 6},
    ],
  },
  {
    'id': OnboardingKeys.equipment,
    'title': 'Where do you train?',
    'detail': 'Your plan only uses what you have.',
    'kind': 'grid',
    'answers': <Map<String, Object>>[
      {
        'label': 'Full gym',
        'detail': 'Machines, cables, barbells and dumbbells',
        'value': 'gym',
      },
      {
        'label': 'Dumbbells at home',
        'detail': 'Dumbbells, and a bench if you have one',
        'value': 'dumbbells',
      },
      {
        'label': 'No equipment',
        'detail': 'Just you and the floor',
        'value': 'none',
      },
    ],
  },
];

/// Under the day row, until a Beginner picks 5 or 6 days.
const kDaysNote = '3 days is a great start. Your plan rotates its workouts across them.';

/// Under question 1's answers (owner, 21 Oct: the Settings path went from
/// its detail line).
const kLevelChangeLater = 'You can change this later in Settings.';

/// What a Beginner who picks 5 or 6 days sees under the day row.
const kBeginnerRotationNote = '3 days gives the best results in your first 2 months. '
    'Extra days just repeat your plan\'s workouts.';
