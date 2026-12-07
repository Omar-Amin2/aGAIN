import 'ar_catalog.dart';

/// An Arabic noun's counted forms: [one] alone ("مجموعة"), its [dual]
/// ("مجموعتان"), the [plural] used from 3 to 10 ("مجموعات"), and whether it
/// is feminine (for "واحدة").
class ArNoun {
  const ArNoun(this.one, this.dual, this.plural, {this.feminine = false});
  final String one;
  final String dual;
  final String plural;
  final bool feminine;
}

/// The nouns the app counts (`plural(n, 'set')`), by their English form.
const arNouns = <String, ArNoun>{
  'workout': ArNoun('تمرين', 'تمرينان', 'تمارين'),
  'set': ArNoun('مجموعة', 'مجموعتان', 'مجموعات', feminine: true),
  'routine': ArNoun('روتين', 'روتينان', 'روتينات'),
  'rep': ArNoun('تكرار', 'تكراران', 'تكرارات'),
  'exercise': ArNoun('تمرين', 'تمرينان', 'تمارين'),
  'day': ArNoun('يوم', 'يومان', 'أيام'),
  'change': ArNoun('تغيير', 'تغييران', 'تغييرات'),
  'row': ArNoun('صف', 'صفان', 'صفوف'),
  'logged set': ArNoun('مجموعة مسجلة', 'مجموعتان مسجلتان', 'مجموعات مسجلة', feminine: true),
  'week': ArNoun('أسبوع', 'أسبوعان', 'أسابيع'),
  'timed or distance set':
      ArNoun('مجموعة بالوقت أو المسافة', 'مجموعتان بالوقت أو المسافة', 'مجموعات بالوقت أو المسافة', feminine: true),
  'planned set': ArNoun('مجموعة مخططة', 'مجموعتان مخططتان', 'مجموعات مخططة', feminine: true),
  'photo': ArNoun('صورة', 'صورتان', 'صور', feminine: true),
  'warm-up': ArNoun('إحماء', 'إحماءان', 'إحماءات'),
  'second': ArNoun('ثانية', 'ثانيتان', 'ثوانٍ', feminine: true),
  'saved routine': ArNoun('روتين محفوظ', 'روتينان محفوظان', 'روتينات محفوظة'),
  'progress photo': ArNoun('صورة تقدم', 'صورتا تقدم', 'صور تقدم', feminine: true),
  'new workout': ArNoun('تمرين جديد', 'تمرينان جديدان', 'تمارين جديدة'),
  'new exercise': ArNoun('تمرين جديد', 'تمرينان جديدان', 'تمارين جديدة'),
  'more record': ArNoun('رقم قياسي آخر', 'رقمان قياسيان آخران', 'أرقام قياسية أخرى'),
  'more lift': ArNoun('تمرين آخر', 'تمرينان آخران', 'تمارين أخرى'),
  'minute': ArNoun('دقيقة', 'دقيقتان', 'دقائق', feminine: true),
  'hour': ArNoun('ساعة', 'ساعتان', 'ساعات', feminine: true),
  'goal': ArNoun('هدف', 'هدفان', 'أهداف'),
  'time': ArNoun('مرة', 'مرتان', 'مرات', feminine: true),
  'custom setting': ArNoun('إعداد مخصص', 'إعدادان مخصصان', 'إعدادات مخصصة'),
  'finished workout': ArNoun('تمرين مكتمل', 'تمرينان مكتملان', 'تمارين مكتملة'),
  'duplicate routine': ArNoun('روتين مكرر', 'روتينان مكرران', 'روتينات مكررة'),
  'duplicate day': ArNoun('يوم مكرر', 'يومان مكرران', 'أيام مكررة'),
  'duplicate goal': ArNoun('هدف مكرر', 'هدفان مكرران', 'أهداف مكررة'),
  'record': ArNoun('رقم قياسي', 'رقمان قياسيان', 'أرقام قياسية'),
  'lift': ArNoun('تمرين', 'تمرينان', 'تمارين'),
  'measurement': ArNoun('قياس', 'قياسان', 'قياسات'),
  'value': ArNoun('قيمة', 'قيمتان', 'قيم', feminine: true),
  'scan': ArNoun('فحص', 'فحصان', 'فحوصات'),
  'entry': ArNoun('إدخال', 'إدخالان', 'إدخالات'),
  'program': ArNoun('برنامج', 'برنامجان', 'برامج'),
  'folder': ArNoun('مجلد', 'مجلدان', 'مجلدات'),
  'plan': ArNoun('خطة', 'خطتان', 'خطط', feminine: true),
  'weight-only set': ArNoun('مجموعة بالوزن فقط', 'مجموعتان بالوزن فقط', 'مجموعات بالوزن فقط', feminine: true),
  'RPE': ArNoun('قيمة RPE', 'قيمتا RPE', 'قيم RPE', feminine: true),
  'step': ArNoun('خطوة', 'خطوتان', 'خطوات', feminine: true),
};

/// [n] [noun] in Arabic: "مجموعة واحدة", "مجموعتان", "3 مجموعات", "11
/// مجموعة" (from 11 on, and for 0, the singular). A noun not in [arNouns]
/// is counted with its catalog translation, as "n word".
String arPlural(int n, String noun) {
  final forms = arNouns[noun];
  if (forms == null) return '$n ${arCatalog[noun] ?? noun}';
  if (n == 1) return '${forms.one} ${forms.feminine ? 'واحدة' : 'واحد'}';
  if (n == 2) return forms.dual;
  final tens = n % 100;
  if (tens >= 3 && tens <= 10) return '$n ${forms.plural}';
  return '$n ${forms.one}';
}
