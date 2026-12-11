import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/form_check.dart';

void main() {
  tearDown(L10n.reset);

  test('FormCritique.fromJson parses valid payload and round-trips toJson', () {
    final raw = {
      'cameraAngle': 'angle45',
      'angleNote': 'Slight rear-quarter view.',
      'score': 8,
      'summary': 'Controlled descent and solid bracing.',
      'topFix': 'Keep heels planted on the ascent.',
      'checkpoints': [
        {
          'name': 'Depth',
          'status': 'good',
          'timestampSec': 2.5,
          'note': 'Hits parallel cleanly.',
        },
        {
          'name': 'Left knee',
          'status': 'unclear',
          'timestampSec': 3.1,
          'note': 'Blocked by rack upright.',
        },
      ],
    };
    final critique = FormCritique.fromJson(raw, usage: {'remainingToday': 4, 'remainingMonth': 29});
    expect(critique.cameraAngle, FormCameraAngle.angle45);
    expect(critique.score, 8);
    expect(critique.topFix, 'Keep heels planted on the ascent.');
    expect(critique.checkpoints, hasLength(2));
    expect(critique.checkpoints[0].status, CheckpointStatus.good);
    expect(critique.checkpoints[1].status, CheckpointStatus.unclear);
    expect(critique.remainingToday, 4);
    expect(critique.remainingMonth, 29);

    final roundTrip = FormCritique.fromJson(critique.toJson());
    expect(roundTrip.toJson(), raw);
  });

  test('FormCritique.fromJson clamps out-of-range scores and rejects invalid data', () {
    final clamped = FormCritique.fromJson({
      'cameraAngle': 'side',
      'score': 15,
      'summary': 'Solid.',
      'checkpoints': const [],
    });
    expect(clamped.score, 10);
    expect(clamped.angleNote, '');
    expect(clamped.topFix, '');

    expect(
      () => FormCritique.fromJson({'cameraAngle': 'bad', 'score': 5, 'summary': 'ok', 'checkpoints': []}),
      throwsFormatException,
    );
    expect(
      () => FormCritique.fromJson({'cameraAngle': 'side', 'score': 5, 'summary': '  ', 'checkpoints': []}),
      throwsFormatException,
    );
    expect(
      () => FormCritique.fromJson({
        'cameraAngle': 'side',
        'score': 5,
        'summary': 'ok',
        'checkpoints': [
          {'name': 'Depth', 'status': 'unknown', 'timestampSec': 1.0, 'note': ''},
        ],
      }),
      throwsFormatException,
    );
  });
}
