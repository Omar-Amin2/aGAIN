/// Short form cues (roadmap §4.3 `Feature.formCues`, §4.12; levels doc
/// §9.2): what a Beginner reads on an exercise card. P5b draws them: the
/// first cue as the one line under the card's name (falling back to the
/// library's first instruction for an exercise with none here), and every
/// cue in the "More tips" `ExpansionTile`.
///
/// Plain data, in plain words, one idea a line. Every starter-program
/// exercise has cues, and every id is one of the bundled library's
/// (`test/data/starter_programs_test.dart`). They describe how a move is
/// usually done; they aren't medical advice, and the session's "Something
/// hurt?" sheet (P5b) says to stop and ask a professional.
library;

import '../l10n/ar_form_cues.dart';
import '../l10n/l10n.dart';

abstract final class FormCues {
  /// Cues by exercise id, the most important first.
  static const byExercise = <String, List<String>>{
    'again-Dumbbell_Romanian_Deadlift': [
      'Push your hips back with the dumbbells close to your legs.',
      'Knees slightly bent and still.',
      'Stop when your hamstrings stretch and your back is still flat.',
      'Squeeze your glutes to stand.',
    ],
    'again-Dumbbell_Hip_Thrust': [
      'Upper back on a bench; drive your hips up until level.',
      'Hold the dumbbell still on your hips with both hands.',
      'Chin tucked, ribs down.',
      'Squeeze your glutes at the top.',
    ],
    'again-Dumbbell_Front_Squat': [
      'Elbows high, dumbbells on your shoulders, sit straight down.',
      'Chest up the whole way.',
      'Knees track over your toes.',
    ],
    'again-Dumbbell_Good_Morning': [
      'Hold the dumbbell tight to your chest.',
      'Back flat, knees slightly bent.',
      'Go only as low as your back stays flat.',
    ],
    'again-Dumbbell_Sumo_Deadlift': [
      'Wide stance, toes out, the dumbbell between your heels.',
      'Push your knees out over your toes.',
      'Back flat, chest up as you stand.',
    ],
    // Legs
    'seed-leg-press': [
      'Feet flat; lower until your knees bend to about 90°.',
      'Press through your whole foot, not your toes.',
      'Keep your lower back against the pad.',
      "Don't snap your knees straight at the top.",
    ],
    'seed-back-squat': [
      'Brace, sit down between your heels, then drive up.',
      'The bar sits on your upper back, not your neck.',
      'Knees follow your toes.',
      'Set the safety bars just below your lowest point.',
    ],
    'fedb-Front_Barbell_Squat': [
      'Elbows high, bar on your shoulders, sit straight down.',
      'Fingertips under the bar are enough.',
      'Chest up the whole way.',
      'Set the safety bars just below your lowest point.',
    ],
    'fedb-Goblet_Squat': [
      'Hold the weight at your chest and sit between your heels.',
      'Elbows inside your knees at the bottom.',
      'Chest up; knees follow your toes.',
      'Push the floor away to stand.',
    ],
    'fedb-Bodyweight_Squat': [
      'Sit back and down, chest up, heels on the floor.',
      'Feet about shoulder width apart.',
      'Knees follow your toes.',
      'Go as deep as you can with your heels down.',
    ],
    'fedb-Dumbbell_Lunges': [
      'Step forward and lower until both knees bend to about 90°.',
      'Keep your torso upright.',
      'Front knee over your foot.',
      'Push through the front heel to step back.',
    ],
    'fedb-Bodyweight_Walking_Lunge': [
      'Take a long step and lower the back knee toward the floor.',
      'Keep your torso upright.',
      'Front knee over your foot.',
      'Step through into the next rep.',
    ],
    'fedb-Split_Squat_with_Dumbbells': [
      'Drop the back knee straight down; front heel stays planted.',
      'Long stance, torso upright.',
      'Most of your weight on the front leg.',
      'Stand by pushing through the front heel.',
    ],
    'fedb-Dumbbell_Step_Ups': [
      'Whole foot on the step; drive up through that heel.',
      'Use a sturdy step or box.',
      "Don't push off with the back foot.",
      'Step down with control.',
    ],
    'fedb-Barbell_Deadlift': [
      'Bar over mid-foot, back flat, push the floor away.',
      'Shins touch the bar before you lift.',
      'Brace before every rep.',
      'Finish by squeezing your glutes, not leaning back.',
    ],
    'fedb-Romanian_Deadlift': [
      'Push your hips back with the bar close to your legs.',
      'Knees slightly bent and still.',
      'Stop when your hamstrings stretch and your back is still flat.',
      'Squeeze your glutes to stand.',
    ],
    'fedb-Stiff-Legged_Dumbbell_Deadlift': [
      'Push your hips back; the dumbbells slide down your legs.',
      'Back flat, knees slightly bent.',
      'Go only as low as your back stays flat.',
      'Squeeze your glutes to stand.',
    ],
    'fedb-Barbell_Hip_Thrust': [
      'Upper back on a bench; drive your hips up until level.',
      'Pad the bar where it sits on your hips.',
      'Chin tucked, ribs down.',
      'Squeeze your glutes at the top.',
    ],
    'fedb-Butt_Lift_Bridge': [
      'Drive through your heels and squeeze your glutes at the top.',
      'Feet flat, close to your glutes.',
      "Ribs down: don't arch your lower back.",
      'Pause for a second at the top.',
    ],
    'fedb-Single_Leg_Glute_Bridge': [
      'One foot down, the other leg up; lift your hips level.',
      'Drive through the heel on the floor.',
      "Keep your hips from tipping to one side.",
      'Pause for a second at the top.',
    ],
    'fedb-Lying_Leg_Curls': [
      'Curl your heels toward your glutes; hips stay down.',
      'The pad sits just above your heels.',
      'Lower slowly.',
      "Don't lift your hips off the bench.",
    ],
    'fedb-Seated_Leg_Curl': [
      'Curl your heels under you, then lower slowly.',
      'The pad sits just above your heels.',
      'Thigh pad snug on your legs.',
      "Don't let the weight drop.",
    ],
    'fedb-Leg_Extensions': [
      'Straighten your knees, pause, lower slowly.',
      "Line your knees up with the machine's pivot.",
      'The pad sits on your lower shins.',
      "Don't kick the weight up.",
    ],
    'fedb-Standing_Calf_Raises': [
      'Rise high on your toes, then lower slowly into a stretch.',
      'Knees straight but not locked.',
      'Pause at the top.',
      'Full range beats heavy weight.',
    ],
    'fedb-Seated_Calf_Raise': [
      'Push up through the balls of your feet, then lower slowly.',
      'Pad snug on your thighs.',
      'Pause at the top.',
      'Get a full stretch at the bottom.',
    ],
    'fedb-Standing_Dumbbell_Calf_Raise': [
      'Rise high on your toes, then lower slowly.',
      'Hold the dumbbells at your sides.',
      'A step lets your heels go lower.',
      'Hold a wall for balance if you need to.',
    ],
    // Chest
    'seed-bench-press': [
      'Lower the bar to mid-chest, then press it up over your shoulders.',
      'Feet flat, shoulder blades squeezed together.',
      'Wrists straight, the bar over your elbows.',
      'Use a spotter or the safety arms when you go heavy.',
    ],
    'fedb-Close-Grip_Barbell_Bench_Press': [
      'Hands shoulder width apart; elbows close as you lower.',
      'Lower to the bottom of your chest.',
      'Wrists straight.',
      'Use a spotter or the safety arms when you go heavy.',
    ],
    'seed-chest-press-machine': [
      'Handles at mid-chest; press out and squeeze.',
      'Set the seat so the handles line up with mid-chest.',
      'Shoulders down and back against the pad.',
      'Lower slowly, stopping before the weights touch.',
    ],
    'fedb-Dumbbell_Bench_Press': [
      'Lower to chest level, then press up and slightly in.',
      'Feet flat on the floor.',
      'Elbows at about 45° from your body.',
      'Control the dumbbells on the way down.',
    ],
    'fedb-Incline_Dumbbell_Press': [
      'Bench at about 30°; press up over your upper chest.',
      'Feet flat on the floor.',
      'Lower to chest level with control.',
      'Elbows at about 45° from your body.',
    ],
    'fedb-Dumbbell_Floor_Press': [
      'Lower until your upper arms touch the floor, then press.',
      'Lie with your knees bent and feet flat.',
      "Touch the floor lightly; don't bounce.",
      'Wrists straight over your elbows.',
    ],
    'fedb-Pushups': [
      'Body in a straight line; chest to just above the floor.',
      'Hands a little wider than your shoulders.',
      'Squeeze your glutes and stomach.',
      'Elbows at about 45° from your body.',
    ],
    'fedb-Incline_Push-Up': [
      'Hands on a bench or wall, body in a straight line.',
      'The higher your hands, the easier it is.',
      'Bring your chest to the edge.',
      'Squeeze your glutes.',
    ],
    'fedb-Push-Ups_With_Feet_Elevated': [
      'Feet on a step, body in a straight line, chest down.',
      'The higher your feet, the harder it is.',
      "Don't let your hips sag.",
      'Elbows at about 45° from your body.',
    ],
    'fedb-Butterfly': [
      'Bring the handles together in front of your chest.',
      'Set the seat so the handles are at chest height.',
      'Keep a soft bend in your elbows.',
      'Open slowly until you feel a stretch.',
    ],
    'fedb-Dumbbell_Flyes': [
      'Open your arms wide with a soft bend, then hug them back up.',
      'Keep the elbow bend the same all the way.',
      'Go down to a stretch, not to pain.',
      'A light weight is plenty.',
    ],
    // Back
    'seed-lat-pulldown': [
      'Pull the bar to your upper chest, elbows down.',
      'Lock your thighs under the pads.',
      "Lean back a little; don't swing.",
      'Let your arms straighten fully at the top.',
    ],
    'fedb-Pullups': [
      'Pull your chest toward the bar, then lower all the way.',
      'Hands a little wider than your shoulders.',
      'Pull your shoulders down before you pull up.',
      'No swinging.',
    ],
    'seed-seated-cable-row': [
      'Pull to your stomach and squeeze your shoulder blades.',
      'Sit tall and keep your torso still.',
      'Lead with your elbows.',
      'Let your arms straighten without rounding your back.',
    ],
    'fedb-Bent_Over_Barbell_Row': [
      'Hinge forward, back flat, pull the bar to your stomach.',
      'Knees soft, the bar close to your legs.',
      'Lead with your elbows.',
      "Don't stand up to lift it.",
    ],
    'fedb-One-Arm_Dumbbell_Row': [
      'Pull the dumbbell to your hip with your back flat.',
      'Rest a hand and knee on a bench or chair.',
      'Lead with your elbow.',
      "Don't twist your torso to lift it.",
    ],
    'fedb-Bent_Over_Two-Dumbbell_Row': [
      'Hinge forward, back flat, pull both dumbbells to your hips.',
      'Knees soft, chest over your feet.',
      'Squeeze your shoulder blades at the top.',
      'Lower with control.',
    ],
    'fedb-Superman': [
      'Lift your arms and legs a little; keep your neck long.',
      'Look at the floor.',
      'Hold for a breath at the top.',
      'Small and controlled beats high.',
    ],
    // Shoulders
    'seed-overhead-press': [
      'Squeeze your glutes and press the bar straight up.',
      'The bar starts on your upper chest.',
      'Move your head back, then through, as the bar passes.',
      "Don't lean back.",
    ],
    'fedb-Dumbbell_Shoulder_Press': [
      "Press straight up; don't arch your back.",
      'Start with the dumbbells at shoulder height, palms forward.',
      'Brace your stomach and squeeze your glutes.',
      'Stop just short of locking out.',
    ],
    'fedb-Seated_Dumbbell_Press': [
      'Sit tall and press up without arching your back.',
      'Start with the dumbbells at shoulder height.',
      'Back against the bench or chair.',
      'Stop just short of locking out.',
    ],
    'fedb-Side_Lateral_Raise': [
      'Raise the dumbbells to shoulder height, elbows slightly bent.',
      'Lead with your elbows.',
      'Light weight, no swinging.',
      'Lower slowly.',
    ],
    'fedb-Face_Pull': [
      'Pull the rope to your face, elbows high and wide.',
      'Set the cable at upper-chest height or higher.',
      'Pull the rope apart as it comes in.',
      'Squeeze your upper back.',
    ],
    // Arms
    'seed-bicep-curl': [
      'Elbows at your sides; curl without swinging.',
      'Turn your palms up as you curl.',
      'Lower all the way, slowly.',
      "Stand tall; don't lean back.",
    ],
    'fedb-Hammer_Curls': [
      'Palms facing in; curl without swinging.',
      'Elbows at your sides.',
      'Lower all the way.',
      'One arm at a time or both together.',
    ],
    'fedb-Barbell_Curl': [
      'Elbows at your sides; curl the bar without swinging.',
      'Hands shoulder width apart.',
      'Lower all the way.',
      'Stand tall.',
    ],
    'fedb-Incline_Dumbbell_Curl': [
      'Lie back on an incline bench and curl with your arms hanging.',
      'Keep your upper arms still.',
      'Lower all the way for the stretch.',
      'Go lighter than your usual curls.',
    ],
    'seed-tricep-pushdown': [
      'Elbows pinned to your sides; push down until straight.',
      'Stand tall with a slight forward lean.',
      'Only your forearms move.',
      'Control the way up.',
    ],
    'fedb-Triceps_Pushdown_-_Rope_Attachment': [
      'Elbows pinned; push down and pull the rope apart.',
      'Stand tall with a slight forward lean.',
      'Only your forearms move.',
      'Control the way up.',
    ],
    'fedb-Standing_Dumbbell_Triceps_Extension': [
      'Elbows point up; lower the dumbbell behind your head.',
      'Hold one dumbbell with both hands.',
      'Keep your elbows close to your head.',
      "Brace so your back doesn't arch.",
    ],
    // Core
    'seed-cable-crunch': [
      'Curl your ribs toward your hips; your hips stay still.',
      'Hold the rope beside your head.',
      'Move from your stomach, not your arms.',
      'Breathe out as you crunch.',
    ],
    'fedb-Crunches': [
      'Curl your shoulders off the floor; lower back stays down.',
      "Hands by your head; don't pull on your neck.",
      'Breathe out as you curl.',
      'Lower slowly.',
    ],
    'fedb-Dead_Bug': [
      'Lower back pressed down while the opposite arm and leg reach.',
      'Move slowly and breathe out as you reach.',
      'Stop the reach before your back lifts.',
      'Switch sides every rep.',
    ],
  };

  /// The one line under the card's name; null when [exerciseId] has none
  /// (P5b then shows the library's first instruction).
  static String? cueFor(String exerciseId) {
    final tips = tipsFor(exerciseId);
    return tips.isEmpty ? null : tips.first;
  }

  /// "More tips": every cue for [exerciseId], or none; in Arabic, the
  /// Arabic ones ([arFormCues]).
  static List<String> tipsFor(String exerciseId) =>
      (L10n.isArabic ? arFormCues[exerciseId] : null) ?? byExercise[exerciseId] ?? const [];
}
