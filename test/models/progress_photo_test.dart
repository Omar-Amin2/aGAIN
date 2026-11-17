import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/progress_photo.dart';

void main() {
  final takenAt = DateTime(2026, 10, 3, 7, 45);

  test('sharedWith, checkinId and pose round-trip; a photo without them is stored as before', () {
    final plain = ProgressPhoto(id: 'a', imagePath: 'progress/1.jpg', takenAt: takenAt);
    expect(plain.toMap(), {
      'imagePath': 'progress/1.jpg',
      'takenAt': takenAt.millisecondsSinceEpoch,
      'note': null,
    });
    final readPlain = ProgressPhoto.fromEntry('a', plain.toMap())!;
    expect((readPlain.sharedWith, readPlain.checkinId, readPlain.pose), (null, null, null));

    final tagged = ProgressPhoto(
      id: 'b',
      imagePath: 'progress/2.jpg',
      takenAt: takenAt,
      sharedWith: 'coach_me',
      checkinId: 'c1',
      pose: PhotoPose.side,
    );
    expect(tagged.toMap(), containsPair('sharedWith', 'coach_me'));
    expect(tagged.toMap(), containsPair('checkinId', 'c1'));
    expect(tagged.toMap(), containsPair('pose', 'side'));
    final read = ProgressPhoto.fromEntry('b', tagged.toMap())!;
    expect((read.sharedWith, read.checkinId, read.pose), ('coach_me', 'c1', PhotoPose.side));
  });

  test('values that are not what they should be read as unset', () {
    final read = ProgressPhoto.fromEntry('a', {
      'imagePath': 'progress/1.jpg',
      'takenAt': 1,
      'sharedWith': '',
      'checkinId': 4,
      'pose': 'upside-down',
    })!;
    expect((read.sharedWith, read.checkinId, read.pose), (null, null, null));
  });

  test('copyWith can set and clear them', () {
    final photo = ProgressPhoto(id: 'a', imagePath: 'progress/1.jpg', takenAt: takenAt);
    final shared = photo.copyWith(sharedWith: () => 'l', checkinId: () => 'c', pose: () => PhotoPose.back);
    expect((shared.sharedWith, shared.checkinId, shared.pose), ('l', 'c', PhotoPose.back));
    final cleared = shared.copyWith(sharedWith: () => null);
    expect((cleared.sharedWith, cleared.checkinId), (null, 'c'));
  });
}
