import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/public_profile.dart';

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
}
