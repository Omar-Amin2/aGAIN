/// Arabic names for the library exercises the app leans on (the starter
/// programs, the demo, swaps and form tips), by id: shown in Arabic, stored
/// in English. An exercise not here keeps its English name.
const arExerciseNames = <String, String>{
  // The app's own dumbbell versions (tool/data/again_exercises.json).
  'again-Dumbbell_Front_Squat': 'سكوات أمامي بالدمبل', // Dumbbell Front Squat
  'again-Dumbbell_Good_Morning': 'جود مورنينج بالدمبل', // Dumbbell Good Morning
  'again-Dumbbell_Hip_Thrust': 'هيب ثرست بالدمبل', // Dumbbell Hip Thrust
  'again-Dumbbell_Romanian_Deadlift': 'ديدلفت روماني بالدمبل', // Dumbbell Romanian Deadlift
  'again-Dumbbell_Sumo_Deadlift': 'ديدلفت سومو بالدمبل', // Dumbbell Sumo Deadlift
  'fedb-Barbell_Curl': 'كيرل بالبار', // Barbell Curl
  'fedb-Barbell_Deadlift': 'ديدلفت بالبار', // Barbell Deadlift
  'fedb-Barbell_Hip_Thrust': 'هيب ثرست بالبار', // Barbell Hip Thrust
  'fedb-Barbell_Incline_Bench_Press_-_Medium_Grip': 'ضغط صدر مائل بالبار (قبضة متوسطة)', // Barbell Incline Bench Press - Medium Grip
  'fedb-Barbell_Walking_Lunge': 'طعن مشي بالبار', // Barbell Walking Lunge
  'fedb-Bench_Dips': 'غطس على البنش', // Bench Dips
  'fedb-Bent_Over_Barbell_Row': 'تجديف بالبار منحنياً', // Bent Over Barbell Row
  'fedb-Bent_Over_Two-Dumbbell_Row': 'تجديف بالدمبلين منحنياً', // Bent Over Two-Dumbbell Row
  'fedb-Bodyweight_Squat': 'سكوات بوزن الجسم', // Bodyweight Squat
  'fedb-Bodyweight_Walking_Lunge': 'طعن مشي بوزن الجسم', // Bodyweight Walking Lunge
  'fedb-Butt_Lift_Bridge': 'رفع الحوض (جسر)', // Butt Lift (Bridge)
  'fedb-Butterfly': 'فراشة (بك ديك)', // Butterfly
  'fedb-Cable_Deadlifts': 'ديدلفت بالكابل', // Cable Deadlifts
  'fedb-Cable_Hammer_Curls_-_Rope_Attachment': 'هامر كيرل بالكابل (حبل)', // Cable Hammer Curls - Rope Attachment
  'fedb-Cable_Rear_Delt_Fly': 'تفتيح كتف خلفي بالكابل', // Cable Rear Delt Fly
  'fedb-Cable_Seated_Lateral_Raise': 'رفرفة جانبية بالكابل جالساً', // Cable Seated Lateral Raise
  'fedb-Chin-Up': 'عقلة بقبضة معكوسة', // Chin-Up
  'fedb-Close-Grip_Barbell_Bench_Press': 'ضغط صدر بالبار بقبضة ضيقة', // Close-Grip Barbell Bench Press
  'fedb-Close-Grip_Front_Lat_Pulldown': 'سحب أمامي بقبضة ضيقة', // Close-Grip Front Lat Pulldown
  'fedb-Crunches': 'كرانش', // Crunches
  'fedb-Dead_Bug': 'ديد بج', // Dead Bug
  'fedb-Dumbbell_Bench_Press': 'ضغط صدر بالدمبل', // Dumbbell Bench Press
  'fedb-Dumbbell_Floor_Press': 'ضغط بالدمبل على الأرض', // Dumbbell Floor Press
  'fedb-Dumbbell_Flyes': 'تفتيح بالدمبل', // Dumbbell Flyes
  'fedb-Dumbbell_Lunges': 'طعن بالدمبل', // Dumbbell Lunges
  'fedb-Dumbbell_Seated_One-Leg_Calf_Raise': 'سمانة جالساً بالدمبل برجل واحدة', // Dumbbell Seated One-Leg Calf Raise
  'fedb-Dumbbell_Shoulder_Press': 'ضغط كتف بالدمبل', // Dumbbell Shoulder Press
  'fedb-Dumbbell_Squat': 'سكوات بالدمبل', // Dumbbell Squat
  'fedb-Dumbbell_Step_Ups': 'صعود بالدمبل', // Dumbbell Step Ups
  'fedb-EZ-Bar_Curl': 'كيرل بالبار المعرج', // EZ-Bar Curl
  'fedb-Face_Pull': 'فيس بول', // Face Pull
  'fedb-Front_Barbell_Squat': 'سكوات أمامي بالبار', // Front Barbell Squat
  'fedb-Glute_Kickback': 'ركلة خلفية للأرداف', // Glute Kickback
  'fedb-Goblet_Squat': 'جوبلت سكوات', // Goblet Squat
  'fedb-Hack_Squat': 'هاك سكوات', // Hack Squat
  'fedb-Hammer_Curls': 'هامر كيرل', // Hammer Curls
  'fedb-Hyperextensions_Back_Extensions': 'تمديد الظهر', // Hyperextensions (Back Extensions)
  'fedb-Incline_Dumbbell_Curl': 'كيرل بالدمبل على بنش مائل', // Incline Dumbbell Curl
  'fedb-Incline_Dumbbell_Flyes': 'تفتيح مائل بالدمبل', // Incline Dumbbell Flyes
  'fedb-Incline_Dumbbell_Press': 'ضغط مائل بالدمبل', // Incline Dumbbell Press
  'fedb-Incline_Push-Up': 'ضغط مائل (اليدان مرفوعتان)', // Incline Push-Up
  'fedb-Inverted_Row': 'تجديف مقلوب', // Inverted Row
  'fedb-Kettlebell_One-Legged_Deadlift': 'ديدلفت برجل واحدة بالكيتلبل', // Kettlebell One-Legged Deadlift
  'fedb-Leg_Extensions': 'رجل أمامي (ليج إكستنشن)', // Leg Extensions
  'fedb-Leverage_Incline_Chest_Press': 'ضغط صدر مائل بالجهاز', // Leverage Incline Chest Press
  'fedb-Leverage_Iso_Row': 'تجديف بالجهاز', // Leverage Iso Row
  'fedb-Leverage_Shoulder_Press': 'ضغط كتف بالجهاز', // Leverage Shoulder Press
  'fedb-Lying_Leg_Curls': 'رجل خلفي نائماً', // Lying Leg Curls
  'fedb-Machine_Bench_Press': 'ضغط صدر بالجهاز', // Machine Bench Press
  'fedb-Machine_Bicep_Curl': 'بايسبس بالجهاز', // Machine Bicep Curl
  'fedb-Machine_Shoulder_Military_Press': 'ضغط كتف عسكري بالجهاز', // Machine Shoulder (Military) Press
  'fedb-Machine_Triceps_Extension': 'ترايسبس بالجهاز', // Machine Triceps Extension
  'fedb-One-Arm_Dumbbell_Row': 'تجديف بالدمبل بيد واحدة', // One-Arm Dumbbell Row
  'fedb-Plank': 'بلانك', // Plank
  'fedb-Pullups': 'عقلة', // Pullups
  'fedb-Push-Up_Wide': 'ضغط بفتحة واسعة', // Push-Up Wide
  'fedb-Push-Ups_With_Feet_Elevated': 'ضغط والقدمان مرفوعتان', // Push-Ups With Feet Elevated
  'fedb-Pushups': 'ضغط', // Pushups
  'fedb-Reverse_Crunch': 'كرانش عكسي', // Reverse Crunch
  'fedb-Reverse_Flyes': 'تفتيح عكسي', // Reverse Flyes
  'fedb-Reverse_Machine_Flyes': 'تفتيح عكسي بالجهاز', // Reverse Machine Flyes
  'fedb-Romanian_Deadlift': 'ديدلفت روماني', // Romanian Deadlift
  'fedb-Seated_Calf_Raise': 'سمانة جالساً', // Seated Calf Raise
  'fedb-Seated_Dumbbell_Press': 'ضغط كتف بالدمبل جالساً', // Seated Dumbbell Press
  'fedb-Seated_Leg_Curl': 'رجل خلفي جالساً', // Seated Leg Curl
  'fedb-Seated_Side_Lateral_Raise': 'رفرفة جانبية جالساً', // Seated Side Lateral Raise
  'fedb-Side_Lateral_Raise': 'رفرفة جانبية', // Side Lateral Raise
  'fedb-Single-Leg_Leg_Extension': 'رجل أمامي برجل واحدة', // Single-Leg Leg Extension
  'fedb-Single_Leg_Glute_Bridge': 'جسر الأرداف برجل واحدة', // Single Leg Glute Bridge
  'fedb-Smith_Machine_Bench_Press': 'ضغط صدر على السميث', // Smith Machine Bench Press
  'fedb-Smith_Machine_Calf_Raise': 'سمانة على السميث', // Smith Machine Calf Raise
  'fedb-Smith_Machine_Squat': 'سكوات على السميث', // Smith Machine Squat
  'fedb-Smith_Single-Leg_Split_Squat': 'سبليت سكوات على السميث', // Smith Single-Leg Split Squat
  'fedb-Split_Squat_with_Dumbbells': 'سبليت سكوات بالدمبل', // Split Squat with Dumbbells
  'fedb-Standing_Calf_Raises': 'سمانة واقفاً', // Standing Calf Raises
  'fedb-Standing_Dumbbell_Calf_Raise': 'سمانة واقفاً بالدمبل', // Standing Dumbbell Calf Raise
  'fedb-Standing_Dumbbell_Triceps_Extension': 'ترايسبس بالدمبل خلف الرأس واقفاً', // Standing Dumbbell Triceps Extension
  'fedb-Standing_Leg_Curl': 'رجل خلفي واقفاً', // Standing Leg Curl
  'fedb-Step-up_with_Knee_Raise': 'صعود مع رفع الركبة', // Step-up with Knee Raise
  'fedb-Stiff-Legged_Dumbbell_Deadlift': 'ديدلفت بأرجل مفرودة بالدمبل', // Stiff-Legged Dumbbell Deadlift
  'fedb-Superman': 'سوبرمان', // Superman
  'fedb-Trap_Bar_Deadlift': 'ديدلفت بالبار السداسي', // Trap Bar Deadlift
  'fedb-Tricep_Dumbbell_Kickback': 'ركلة ترايسبس بالدمبل', // Tricep Dumbbell Kickback
  'fedb-Triceps_Pushdown_-_Rope_Attachment': 'ترايسبس بوش داون (حبل)', // Triceps Pushdown - Rope Attachment
  'fedb-Underhand_Cable_Pulldowns': 'سحب بالكابل بقبضة معكوسة', // Underhand Cable Pulldowns
  'seed-back-squat': 'سكوات خلفي', // Back Squat
  'seed-bench-press': 'ضغط صدر بالبار', // Barbell Bench Press
  'seed-bicep-curl': 'بايسبس بالدمبل', // Dumbbell Bicep Curl
  'seed-cable-crunch': 'كرانش بالكابل', // Cable Crunch
  'seed-chest-press-machine': 'جهاز ضغط الصدر', // Chest Press Machine
  'seed-lat-pulldown': 'سحب أمامي (لات بول داون)', // Lat Pulldown
  'seed-leg-press': 'دفع الرجلين (ليج برس)', // Leg Press
  'seed-overhead-press': 'ضغط فوق الرأس', // Overhead Press
  'seed-seated-cable-row': 'تجديف بالكابل جالساً', // Seated Cable Row
  'seed-tricep-pushdown': 'ترايسبس بوش داون', // Tricep Pushdown
};
