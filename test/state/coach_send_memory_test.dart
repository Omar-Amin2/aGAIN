// What a coach last sent each client, and a PDF import being checked (coach-4
// T12): both on this phone only, under coach.*.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/state/coach_send_memory.dart';

void main() {
  late SharedPreferences prefs;
  late CoachSendMemory memory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    memory = CoachSendMemory(prefs);
  });

  test('keepImport/importing/clearImport round-trip under coach.import.<linkId>, apart from lastSent', () async {
    await memory.remember('c_mona', name: 'Sent', daysPerWeek: 2, dayIds: ['a', 'b']);
    expect(memory.importing('c_mona'), isNull);

    await memory.keepImport('c_mona', name: 'Imported', daysPerWeek: 3, dayIds: ['x', 'y', 'z']);
    expect(prefs.containsKey('coach.import.c_mona'), isTrue);
    final kept = memory.importing('c_mona')!;
    expect((kept.name, kept.daysPerWeek), ('Imported', 3));
    expect(kept.dayIds, ['x', 'y', 'z']);
    expect(memory.importing('c_other'), isNull);
    // What was sent is its own record.
    final sent = memory.lastSent('c_mona')!;
    expect((sent.name, sent.daysPerWeek), ('Sent', 2));
    expect(sent.dayIds, ['a', 'b']);

    await memory.clearImport('c_mona');
    expect(memory.importing('c_mona'), isNull);
    expect(prefs.containsKey('coach.import.c_mona'), isFalse);
    expect(memory.lastSent('c_mona'), isNotNull);
  });

  test('a pending answer round-trips and clears', () async {
    expect(memory.pendingImport('c_mona'), isNull);
    final answer = {
      'name': 'Push Pull',
      'daysPerWeek': null,
      'days': [
        {'name': 'Push', 'exercises': <Object?>[]},
      ],
      'used': 4,
      'allowance': 100,
    };
    await memory.keepPendingImport('c_mona', answer);
    expect(prefs.containsKey('coach.import.pending.c_mona'), isTrue);
    expect(memory.pendingImport('c_mona'), answer);
    // Not the import being checked.
    expect(memory.importing('c_mona'), isNull);

    await memory.clearPendingImport('c_mona');
    expect(memory.pendingImport('c_mona'), isNull);
    expect(prefs.containsKey('coach.import.pending.c_mona'), isFalse);
  });

  test("a record that can't be read is none", () async {
    await prefs.setString('coach.import.c_mona', '{"name": 3}');
    await prefs.setString('coach.import.pending.c_mona', '[1, 2]');
    final print = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);
    expect(memory.importing('c_mona'), isNull);
    expect(memory.pendingImport('c_mona'), isNull);
  });

  test('a change tells its listeners', () async {
    var told = 0;
    memory.addListener(() => told++);
    await memory.keepImport('c_mona', name: 'A', dayIds: ['x']);
    await memory.keepPendingImport('c_mona', {'name': 'A'});
    await memory.clearImport('c_mona');
    await memory.clearPendingImport('c_mona');
    expect(told, 4);
  });
}
