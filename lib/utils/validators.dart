import '../l10n/ar_catalog.dart';
import '../l10n/l10n.dart';
/// Form validators. Invalid entries (negative, non-numeric) are rejected here
/// and again by CHECK constraints in the database.
class Validators {
  Validators._();

  /// Largest whole number (reps, sets) the forms and number dialogs accept.
  static const maxCount = 999;

  /// Largest weight the forms and number dialogs accept, in the display unit.
  static const maxWeight = 2000;

  static String? required(String? v, [String field = 'This field']) =>
      (v == null || v.trim().isEmpty) ? tr('{0} is required', [field]) : null;

  static String? positiveInt(String? v, {String field = 'Value'}) {
    final n = int.tryParse(v?.trim() ?? '');
    if (n == null) return tr('Whole number');
    if (n <= 0) return tr('Must be > 0');
    if (n > maxCount) return tr('Too large');
    return null;
  }

  /// A whole number from [min] to [max], such as workouts per week. A
  /// decimal like 0.4 is refused rather than rounded.
  static String? wholeNumber(String? v, {int min = 1, int max = maxCount}) {
    final t = v?.trim() ?? '';
    if (t.isEmpty) return tr('Enter a number');
    final n = int.tryParse(t);
    if (n == null) return tr('Enter a whole number');
    if (n < min) return tr('At least {0}', [min]);
    if (n > max) return tr('At most {0}', [max]);
    return null;
  }

  static String? nonNegativeDouble(String? v) {
    final n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    if (n == null) return tr('Number');
    if (n < 0) return tr('No negatives');
    if (n > maxWeight) return tr('Too large');
    return null;
  }

  static String? optionalPositiveDouble(String? v, {double max = 1000}) {
    if (v == null || v.trim().isEmpty) return null;
    final n = double.tryParse(v.trim().replaceAll(',', '.'));
    if (n == null) return tr('Enter a number');
    if (n <= 0) return tr('Must be greater than 0');
    if (n > max) return tr('Too large');
    return null;
  }

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? v) {
    if (v == null || v.trim().isEmpty) return tr('Email is required');
    return _email.hasMatch(v.trim()) ? null : tr('Enter a valid email');
  }

  static String? password(String? v) {
    if (v == null || v.isEmpty) return tr('Password is required');
    return v.length < 6 ? tr('At least 6 characters') : null;
  }

  static double? parseDouble(String v) =>
      double.tryParse(v.trim().replaceAll(',', '.'));

  /// Whether [typed] is a typed confirmation's [word] ("ERASE", "DELETE"):
  /// in either language, whichever the app is in, so an Arabic keyboard
  /// needs no switch (P8 l10n kept them English; owner, UX audit). Any case,
  /// trimmed, Arabic's short vowels and tatweel ignored.
  static bool typedConfirmMatches(String typed, String word) {
    final t = typed.trim().toUpperCase().replaceAll(RegExp('[ً-ْـ]'), '');
    return t == word || t == arCatalog[word];
  }
}
