import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';

void main() {
  test('save, watch and delete', () async {
    final profiles = FakePublicProfiles();
    expect(await profiles.watch('u1').first, isNull);
    const p = PublicProfile(uid: 'u1', name: 'Omar', bio: 'Hi');
    await profiles.save(p);
    expect(await profiles.watch('u1').first, p);
    await profiles.delete('u1');
    expect(await profiles.watch('u1').first, isNull);
  });

  test('a watch sees later changes', () async {
    final profiles = FakePublicProfiles();
    final seen = <String?>[];
    final sub = profiles.watch('u1').listen((p) => seen.add(p?.name));
    await Future<void>.delayed(Duration.zero);
    await profiles.save(const PublicProfile(uid: 'u1', name: 'Omar'));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen, [null, 'Omar']);
  });

  test('saveName keeps the other fields', () async {
    final profiles = FakePublicProfiles();
    await profiles.save(const PublicProfile(uid: 'u1', name: 'Omar', bio: 'Hi'));
    await profiles.saveName('u1', 'Omar A');
    expect(profiles['u1'], const PublicProfile(uid: 'u1', name: 'Omar A', bio: 'Hi'));
  });

  test('fake refuses a 141-character bio', () async {
    final profiles = FakePublicProfiles();
    expect(
      () => profiles.save(PublicProfile(uid: 'u1', name: 'Omar', bio: 'b' * 141)),
      throwsA(isA<StateError>()),
    );
    await profiles.save(PublicProfile(uid: 'u1', name: 'Omar', bio: 'b' * 140));
  });

  test('fake refuses a bad phone, handle, long name and long gym', () {
    final profiles = FakePublicProfiles();
    for (final p in [
      const PublicProfile(uid: 'u1', name: 'O', phone: '0101234'),
      const PublicProfile(uid: 'u1', name: 'O', instagram: 'omar lifts'),
      PublicProfile(uid: 'u1', name: 'n' * 101),
      PublicProfile(uid: 'u1', name: 'O', gym: 'g' * 61),
    ]) {
      expect(() => profiles.save(p), throwsA(isA<StateError>()));
    }
  });
}
