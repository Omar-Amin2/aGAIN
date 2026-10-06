/// Form validators. Invalid entries (negative, non-numeric) are rejected here
/// and again by CHECK constraints in the database.
class Validators {
  Validators._();

  /// Largest whole number (reps, sets) the forms and number dialogs accept.
  static const maxCount = 999;

  /// Largest weight the forms and number dialogs accept, in the display unit.
  static const maxWeight = 2000;

  static String? required(String? v, [String field = 'This field']) =>
      (v == null || v.trim().isEmpty) ? '$field is required' : null;

  static String? positiveInt(String? v, {String field = 'Value'}) {
    final n = int.tryParse(v?.trim() ?? '');
    if (n == null) return 'Whole number';
    if (n <= 0) return 'Must be > 0';
    if (n > maxCount) return 'Too large';
    return null;
  }

  /// A whole number from [min] to [max], such as workouts per week. A
  /// decimal like 0.4 is refused rather than rounded.
  static String? wholeNumber(String? v, {int min = 1, int max = maxCount}) {
    final t = v?.trim() ?? '';
    if (t.isEmpty) return 'Enter a number';
    final n = int.tryParse(t);
    if (n == null) return 'Enter a whole number';
    if (n < min) return 'At least $min';
    if (n > max) return 'At most $max';
    return null;
  }

  static String? nonNegativeDouble(String? v) {
    final n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    if (n == null) return 'Number';
    if (n < 0) return 'No negatives';
    if (n > maxWeight) return 'Too large';
    return null;
  }

  static String? optionalPositiveDouble(String? v, {double max = 1000}) {
    if (v == null || v.trim().isEmpty) return null;
    final n = double.tryParse(v.trim().replaceAll(',', '.'));
    if (n == null) return 'Enter a number';
    if (n <= 0) return 'Must be greater than 0';
    if (n > max) return 'Too large';
    return null;
  }

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? v) {
    if (v == null || v.trim().isEmpty) return 'Email is required';
    return _email.hasMatch(v.trim()) ? null : 'Enter a valid email';
  }

  static String? password(String? v) {
    if (v == null || v.isEmpty) return 'Password is required';
    return v.length < 6 ? 'At least 6 characters' : null;
  }

  static double? parseDouble(String v) =>
      double.tryParse(v.trim().replaceAll(',', '.'));
}
