import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'mcp_pairing.dart';

/// What the coach routes (functions/src/coach) can go wrong with, as the
/// screens say it. The server's `badRequest`, `internal` and anything unknown
/// are all [server]: nothing the lifter can act on.
enum CoachApiError {
  signedOut,

  /// No answer within [CoachApi.timeout], or no connection.
  offline,
  notAllowed,
  invalidCode,
  expired,
  used,
  ownCode,
  alreadyCoached,
  coachFull,
  tooManyInvites,
  notYourLink,
  server,
}

class CoachApiException implements Exception {
  const CoachApiException(this.error);
  final CoachApiError error;

  @override
  String toString() => 'CoachApiException(${error.name})';
}

/// A code the coach can hand a client: "K7Q2-MPX4", single use.
class CoachInvite {
  const CoachInvite({required this.code, required this.link, required this.expiresAt});
  final String code;
  final Uri link;
  final DateTime expiresAt;
}

/// The coach an invite code belongs to, shown before the client accepts.
class CoachPreview {
  const CoachPreview({required this.uid, required this.name, this.bio, this.gym, this.avatarJpeg});
  final String uid;
  final String name;
  final String? bio;
  final String? gym;
  final Uint8List? avatarJpeg;
}

/// The coach routes (`/api/coach/...`) with the lifter's ID token.
class CoachApi {
  CoachApi({
    http.Client? client,
    this.origin = McpConnect.origin,
    required Future<String?> Function() idToken,
  })  : _client = client ?? http.Client(),
        _idToken = idToken;

  final http.Client _client;
  final String origin;
  final Future<String?> Function() _idToken;

  static const timeout = Duration(seconds: 15);

  /// The server's pairing alphabet (functions/src/mcp/oauth.ts): no 0/O,
  /// 1/I/L, so a scanned or typed character the server never issues is
  /// rejected here already.
  static const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  static final _code = RegExp('^[$_alphabet]{8}\$');

  Future<CoachInvite> createInvite() async {
    final body = await _post('/api/coach/invites');
    final code = body['code'], link = body['link'], at = body['expiresAt'];
    if (code is String && link is String && at is num) {
      final uri = Uri.tryParse(link);
      if (uri != null) {
        return CoachInvite(
            code: code, link: uri, expiresAt: DateTime.fromMillisecondsSinceEpoch(at.toInt()));
      }
    }
    throw const CoachApiException(CoachApiError.server);
  }

  Future<CoachPreview> preview(String code) async {
    final body = await _post('/api/coach/invites/preview', {'code': code});
    final coach = body['coach'];
    if (coach is Map) {
      final uid = coach['uid'], name = coach['name'];
      final bio = coach['bio'], gym = coach['gym'], avatar = coach['avatarJpeg'];
      if (uid is String && name is String) {
        Uint8List? jpeg;
        if (avatar is String) {
          try {
            jpeg = base64Decode(avatar);
          } on FormatException {
            jpeg = null; // The name is worth showing without the picture.
          }
        }
        return CoachPreview(
          uid: uid,
          name: name,
          bio: bio is String ? bio : null,
          gym: gym is String ? gym : null,
          avatarJpeg: jpeg,
        );
      }
    }
    throw const CoachApiException(CoachApiError.server);
  }

  /// Links the signed-in lifter to the coach whose invite [code] is; the new
  /// link's id. [body] is whether the coach may see body measurements.
  Future<String> accept(String code, {required bool body}) async {
    final res = await _post('/api/coach/links/accept', {'code': code, 'body': body});
    final id = res['linkId'];
    if (id is String) return id;
    throw const CoachApiException(CoachApiError.server);
  }

  Future<void> end(String linkId) async {
    await _post('/api/coach/links/${Uri.encodeComponent(linkId)}/end', null, true);
  }

  /// The 8 raw characters of a scanned or typed invite: "K7Q2-MPX4",
  /// "k7q2mpx4" or "https://againgym.web.app/c/K7Q2MPX4"; null for anything
  /// else. An MCP pairing code has the same shape, so the server's
  /// `invalidCode` covers it.
  static String? codeFrom(String scanned) {
    var s = scanned.trim();
    if (s.contains('/') || s.contains(':')) {
      final u = Uri.tryParse(s);
      if (u == null || u.scheme != 'https' || u.host != 'againgym.web.app') return null;
      final parts = u.path.split('/');
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      if (parts.length != 3 || parts[0].isNotEmpty || parts[1] != 'c') return null;
      s = parts[2];
    } else {
      s = s.replaceAll('-', '');
    }
    s = s.toUpperCase();
    return _code.hasMatch(s) ? s : null;
  }

  Future<Map<String, Object?>> _post(String path,
      [Map<String, Object?>? body, bool endsLink = false]) async {
    final String? token;
    try {
      // A token refresh can hang offline too: the same bound as the call.
      token = await _idToken().timeout(timeout);
    } on AuthFailure catch (e) {
      // A token refresh that can't reach Google is offline, not signed out.
      throw CoachApiException(
          e.code == AuthErrorCode.network ? CoachApiError.offline : CoachApiError.signedOut);
    } on SocketException {
      throw const CoachApiException(CoachApiError.offline);
    } on TimeoutException {
      throw const CoachApiException(CoachApiError.offline);
    } on Object {
      throw const CoachApiException(CoachApiError.server);
    }
    if (token == null) throw const CoachApiException(CoachApiError.signedOut);
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$origin$path'),
            headers: {
              'authorization': 'Bearer $token',
              if (body != null) 'content-type': 'application/json',
            },
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(timeout);
    } on SocketException {
      throw const CoachApiException(CoachApiError.offline);
    } on TimeoutException {
      throw const CoachApiException(CoachApiError.offline);
    } on http.ClientException {
      throw const CoachApiException(CoachApiError.offline);
    }
    Map<String, Object?>? json;
    try {
      final v = jsonDecode(res.body);
      if (v is Map<String, Object?>) json = v;
    } on FormatException {
      json = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return json ?? <String, Object?>{};
    final coded = _errorFor(json?['error'], endsLink: endsLink);
    // A 401 from in front of the function carries no code of ours.
    throw CoachApiException(
        coded == CoachApiError.server && res.statusCode == 401 ? CoachApiError.signedOut : coded);
  }

  static CoachApiError _errorFor(Object? code, {required bool endsLink}) => switch (code) {
        'signedOut' => CoachApiError.signedOut,
        'notAllowed' => CoachApiError.notAllowed,
        'invalidCode' => CoachApiError.invalidCode,
        'expired' => CoachApiError.expired,
        'used' => CoachApiError.used,
        'ownCode' => CoachApiError.ownCode,
        'alreadyCoached' => CoachApiError.alreadyCoached,
        'coachFull' => CoachApiError.coachFull,
        'tooManyInvites' => CoachApiError.tooManyInvites,
        'notYourLink' => CoachApiError.notYourLink,
        // To the lifter a link that doesn't exist and one that isn't theirs
        // are the same: "this link isn't yours any more".
        'notFound' when endsLink => CoachApiError.notYourLink,
        _ => CoachApiError.server,
      };
}
