import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/backup_phone.dart';

void main() {
  test('the AI connector and a coach are writers of the account, never the backed-up phone', () {
    expect(nonPhoneWriters, containsAll(['mcp', 'coach']));
    expect(nonPhoneWriters.contains('install-1'), isFalse);
  });
}
