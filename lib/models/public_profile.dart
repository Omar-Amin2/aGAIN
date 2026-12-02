import 'package:flutter/foundation.dart';

import '../utils/units.dart';

/// What a linked coach or client may see of an account (spec §4): a name, how
/// to reach them and a line about them. It lives in its own document,
/// `profiles/{uid}`, so a linked account can read it without reading the
/// account head, which holds consent.
@immutable
class PublicProfile {
  const PublicProfile({
    required this.uid,
    required this.name,
    this.photoVersion,
    this.whatsapp,
    this.phone,
    this.instagram,
    this.bio,
    this.gym,
    this.unit,
    this.tz,
    this.isCoach = false,
    this.isClient = false,
  });

  final String uid;
  final String name;

  /// Bumped on every new photo so other phones know to fetch it again.
  final int? photoVersion;

  /// E.164 like [phone]; WhatsApp numbers are often not the call number.
  final String? whatsapp;

  /// E.164, see [ProfileLimits.normalizePhone].
  final String? phone;

  /// The handle without the `@`.
  final String? instagram;
  final String? bio;
  final String? gym;

  /// The unit the lifter trains in, mirrored from Settings
  /// ([AccountName]): a coach builds their programs in it. Stored `'kg'` or
  /// `'lb'`; anything else reads as none.
  final WeightUnit? unit;

  /// The phone's IANA time zone, mirrored by [AccountName]: a coach's weekly
  /// check-in lands at the client's local time (the server reads it from
  /// here). Kept by a whole-profile save, as [unit] is.
  final String? tz;

  final bool isCoach;
  final bool isClient;

  /// Empty fields are left out, which is what firestore.rules' `validProfile`
  /// accepts (an absent key, never a null).
  Map<String, Object?> toJson() => {
    'name': name,
    'photoVersion': ?photoVersion,
    'whatsapp': ?whatsapp,
    'phone': ?phone,
    'instagram': ?instagram,
    'bio': ?bio,
    'gym': ?gym,
    'unit': ?unit?.name,
    'tz': ?tz,
    if (isCoach) 'isCoach': true,
    if (isClient) 'isClient': true,
  };

  factory PublicProfile.fromJson(String uid, Map<String, Object?> json) => PublicProfile(
    uid: uid,
    name: json['name'] as String? ?? '',
    photoVersion: (json['photoVersion'] as num?)?.toInt(),
    whatsapp: json['whatsapp'] as String?,
    phone: json['phone'] as String?,
    instagram: json['instagram'] as String?,
    bio: json['bio'] as String?,
    gym: json['gym'] as String?,
    unit: WeightUnit.values.where((u) => u.name == json['unit']).firstOrNull,
    tz: json['tz'] as String?,
    isCoach: json['isCoach'] == true,
    isClient: json['isClient'] == true,
  );

  /// A field passed as null keeps its value; use [without] to clear one.
  PublicProfile copyWith({
    String? name,
    int? photoVersion,
    String? whatsapp,
    String? phone,
    String? instagram,
    String? bio,
    String? gym,
    WeightUnit? unit,
    String? tz,
    bool? isCoach,
    bool? isClient,
  }) => PublicProfile(
    uid: uid,
    name: name ?? this.name,
    photoVersion: photoVersion ?? this.photoVersion,
    whatsapp: whatsapp ?? this.whatsapp,
    phone: phone ?? this.phone,
    instagram: instagram ?? this.instagram,
    bio: bio ?? this.bio,
    gym: gym ?? this.gym,
    unit: unit ?? this.unit,
    tz: tz ?? this.tz,
    isCoach: isCoach ?? this.isCoach,
    isClient: isClient ?? this.isClient,
  );

  /// This profile with the contact and about fields given cleared.
  PublicProfile without({
    bool photoVersion = false,
    bool whatsapp = false,
    bool phone = false,
    bool instagram = false,
    bool bio = false,
    bool gym = false,
  }) => PublicProfile(
    uid: uid,
    name: name,
    photoVersion: photoVersion ? null : this.photoVersion,
    whatsapp: whatsapp ? null : this.whatsapp,
    phone: phone ? null : this.phone,
    instagram: instagram ? null : this.instagram,
    bio: bio ? null : this.bio,
    gym: gym ? null : this.gym,
    unit: unit,
    tz: tz,
    isCoach: isCoach,
    isClient: isClient,
  );

  @override
  bool operator ==(Object other) =>
      other is PublicProfile && other.uid == uid && mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hash(uid, Object.hashAll(toJson().entries.map((e) => Object.hash(e.key, e.value))));
}

/// The limits of [PublicProfile]'s fields: must match `validProfile` in
/// firestore.rules.
abstract final class ProfileLimits {
  static const name = 100, bio = 140, gym = 60;
  static final tz = RegExp(r'^[A-Za-z0-9_+\-/]{1,64}$');
  static final phone = RegExp(r'^\+[1-9][0-9]{7,14}$');
  static final instagram = RegExp(r'^[A-Za-z0-9._]{1,30}$');

  /// [input] as E.164, or null when it can't be one. Spaces, dashes and
  /// brackets are dropped; a leading `0` before an Egyptian mobile prefix
  /// (`010`, `011`, `012`, `015`) becomes `+20`, and `00` becomes `+`.
  static String? normalizePhone(String input) {
    var s = input.replaceAll(RegExp(r'[\s\-()\[\]]'), '');
    if (s.startsWith('00')) s = '+${s.substring(2)}';
    if (RegExp(r'^01[0125]').hasMatch(s)) s = '+20${s.substring(1)}';
    return phone.hasMatch(s) ? s : null;
  }
}
