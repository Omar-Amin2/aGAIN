import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  test('an Egyptian mobile number becomes E.164', () {
    expect(ProfileLimits.normalizePhone('010 1234 5678'), '+201012345678');
    expect(ProfileLimits.normalizePhone('(011) 2345-6789'), '+201123456789');
  });

  test('a number with a country code keeps it; junk is refused', () {
    expect(ProfileLimits.normalizePhone('+44 7700 900123'), '+447700900123');
    expect(ProfileLimits.normalizePhone('0044 7700 900123'), '+447700900123');
    expect(ProfileLimits.normalizePhone('12'), isNull);
    expect(ProfileLimits.normalizePhone('0101'), isNull);
    expect(ProfileLimits.normalizePhone('abc'), isNull);
  });

  test('instagram accepts omar.lifts and rejects omar lifts', () {
    expect(ProfileLimits.instagram.hasMatch('omar.lifts'), isTrue);
    expect(ProfileLimits.instagram.hasMatch('omar lifts'), isFalse);
    expect(ProfileLimits.instagram.hasMatch('@omar'), isFalse);
  });

  test('round-trips through toJson', () {
    const p = PublicProfile(
      uid: 'u1',
      name: 'Omar',
      photoVersion: 3,
      whatsapp: '+201012345678',
      phone: '+201012345678',
      instagram: 'omar.lifts',
      bio: 'Lifts',
      gym: 'Iron',
      isCoach: true,
      isClient: true,
    );
    expect(PublicProfile.fromJson('u1', p.toJson()), p);
  });

  test('empty fields are left out of the document', () {
    expect(const PublicProfile(uid: 'u1', name: 'Omar').toJson(), {'name': 'Omar'});
  });

  test('copyWith changes one field; without clears one', () {
    const p = PublicProfile(uid: 'u1', name: 'Omar', bio: 'Hi', gym: 'Iron');
    expect(p.copyWith(bio: 'Yo').bio, 'Yo');
    expect(p.copyWith(bio: 'Yo').gym, 'Iron');
    expect(p.without(gym: true).gym, isNull);
  });

  test('unit round-trips; a fake refuses anything else', () async {
    for (final u in WeightUnit.values) {
      final p = PublicProfile(uid: 'u1', name: 'Mona', unit: u);
      expect(p.toJson()['unit'], u.name);
      expect(PublicProfile.fromJson('u1', p.toJson()), p);
    }
    // Only 'kg' and 'lb' are a unit (firestore.rules' validProfile).
    expect(PublicProfile.fromJson('u1', {'name': 'Mona', 'unit': 'stone'}).unit, isNull);
    expect(const PublicProfile(uid: 'u1', name: 'Mona').toJson().containsKey('unit'), isFalse);

    final fake = FakePublicProfiles();
    await fake.save(const PublicProfile(uid: 'u1', name: 'Mona', bio: 'Hi'));
    await fake.saveUnit('u1', WeightUnit.lb);
    expect(fake['u1']!.unit, WeightUnit.lb);
    expect(fake['u1']!.bio, 'Hi', reason: 'saveUnit leaves the rest');
    expect(() => fake.saveRaw('u1', {'name': 'Mona', 'unit': 'stone'}), throwsStateError);
    expect(fake['u1']!.unit, WeightUnit.lb);
  });

  test('isCoach and isClient, as firestore.rules takes them: true or false, nothing else', () async {
    final fake = FakePublicProfiles();
    await fake.saveRaw('u1', {'name': 'Mona', 'isCoach': true, 'isClient': true});
    await fake.saveRaw('u1', {'name': 'Mona', 'isCoach': false, 'isClient': false});
    await fake.saveRaw('u1', {'name': 'Mona'});
    expect(() => fake.saveRaw('u1', {'name': 'Mona', 'isCoach': 'yes'}), throwsStateError);
    expect(() => fake.saveRaw('u1', {'name': 'Mona', 'isCoach': 1}), throwsStateError);
    expect(() => fake.saveRaw('u1', {'name': 'Mona', 'isClient': 'yes'}), throwsStateError);
    expect(() => fake.saveRaw('u1', {'name': 'Mona', 'isClient': 1}), throwsStateError);
    final rules = File('firestore.rules').readAsStringSync();
    expect(rules, contains("'tz', 'isCoach', 'isClient'])"));
    expect(rules, contains("optBool(data, 'isCoach')"));
    expect(rules, contains("optBool(data, 'isClient')"));
  });

  test('toJson carries tz, so a profile saved after saveTz still has it', () async {
    final fake = FakePublicProfiles();
    await fake.saveName('u1', 'Mona');
    await fake.saveTz('u1', 'Africa/Cairo');
    expect(fake['u1']!.tz, 'Africa/Cairo');
    final json = fake['u1']!.toJson();
    expect(json['tz'], 'Africa/Cairo');
    expect(PublicProfile.fromJson('u1', json).tz, 'Africa/Cairo');
    // A whole-profile save (Profile screen) built from the stored one keeps it.
    await fake.save(fake['u1']!.copyWith(bio: 'Lifts').without(gym: true));
    expect(fake['u1']!.tz, 'Africa/Cairo');
    expect(const PublicProfile(uid: 'u', name: 'n').toJson().containsKey('tz'), isFalse);
  });

  test('a zone the rules would refuse is refused; no profile, no zone', () async {
    final fake = FakePublicProfiles();
    expect(() => fake.saveTz('u1', 'Africa/Cairo'), throwsStateError);
    await fake.saveName('u1', 'Mona');
    expect(() => fake.saveTz('u1', 'Not a zone!'), throwsStateError);
  });
}
