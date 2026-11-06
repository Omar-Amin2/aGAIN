import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/checkin.dart';
import '../../models/coach_program.dart';
import '../routine_share.dart';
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

  /// The coach no longer coaches this client.
  notLinked,

  /// The client's Back up & sync is off, so nothing can reach their phone.
  backupOff,

  /// On accept, the client's own Back up & sync is off.
  backupOffSelf,
  invalidProgram,

  /// The send was replaced by a newer one.
  programReplaced,

  /// The send isn't there, or isn't this client's any more.
  programGone,
  tooManyTemplates,

  /// The coach already asked this client for 5 check-ins today.
  tooManyCheckins,

  /// This phone already sent the check-in that answers the request (the
  /// app's own refusal; the server never answers with it).
  checkinAnswered,

  /// The request was answered elsewhere or replaced before this check-in was
  /// saved (the app's own refusal too).
  checkinClosed,

  /// Without live sync, another phone of the account is the backed-up one:
  /// a check-in or photo shared from this phone would never reach the coach
  /// (the app's own refusal; coach-4 final review I2).
  otherPhoneBacksUp,

  /// An import's file isn't a PDF (or one that can't be read).
  notAPdf,

  /// An import's PDF is over [CoachApi.maxImportBytes].
  pdfTooLarge,

  /// An import's PDF has more than 20 pages.
  tooManyPages,

  /// The model read the PDF as something other than a training plan.
  notAPlan,

  /// The coach used this month's 100 imports.
  importsUsedUp,

  /// The model's answer couldn't be made into a program.
  importFailed,

  /// The model took longer than the server waits.
  importTimedOut,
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

/// A coach's PDF read into a program by the server (`/api/coach/import`),
/// and this month's [used] imports of the [allowance]. Kept on the phone
/// ([toJson]) until the coach opens it in the editor.
class ImportedPlan {
  const ImportedPlan({
    required this.name,
    this.daysPerWeek,
    required this.days,
    required this.used,
    required this.allowance,
  });

  final String name;
  final int? daysPerWeek;
  final List<SharedRoutine> days;
  final int used, allowance;

  Map<String, Object?> toJson() => {
    'name': name,
    'daysPerWeek': daysPerWeek,
    'days': [for (final d in days) d.toJson()],
    'used': used,
    'allowance': allowance,
  };

  /// Throws [FormatException] on anything else, a day
  /// [SharedRoutine.fromJson] refuses among them.
  factory ImportedPlan.fromJson(Map<String, Object?> json) {
    final name = json['name'], perWeek = json['daysPerWeek'], days = json['days'];
    final used = json['used'], allowance = json['allowance'];
    if (name is! String || name.trim().isEmpty) throw const FormatException('An import needs a name.');
    if (perWeek != null && perWeek is! int) throw const FormatException('daysPerWeek is not a number.');
    if (days is! List || days.isEmpty) throw const FormatException('An import needs days.');
    if (used is! int || allowance is! int) throw const FormatException('An import needs its counts.');
    try {
      return ImportedPlan(
        name: name,
        daysPerWeek: perWeek as int?,
        days: [for (final d in days) SharedRoutine.fromJson(d)],
        used: used,
        allowance: allowance,
      );
    } on RoutineShareException catch (e) {
      throw FormatException(e.message);
    }
  }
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

  /// The largest PDF an import takes (functions/src/coach/import.ts).
  static const maxImportBytes = 14 * 1024 * 1024;

  /// How long an import of a [bytes]-long request body waits: 65 s (the
  /// server's 50 s for the model, and the rest) plus 1 s per 256 KB sent, so
  /// a large PDF's upload on mobile data isn't cut as offline (F28).
  static Duration importTimeoutFor(int bytes) => Duration(seconds: 65 + bytes ~/ (256 * 1024));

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

  /// Turns the coach's pushes for link [linkId] on or off: [workouts] when the
  /// client finishes a workout, [prs] when they set a record; a null one stays
  /// as it is. Answers both switches as stored (the route's `notifyWorkouts`
  /// and `notifyPRs`).
  Future<({bool workouts, bool prs})> setNotify(String linkId, {bool? workouts, bool? prs}) async {
    final res = await _post(
      '/api/coach/links/${Uri.encodeComponent(linkId)}/notify',
      {'workouts': ?workouts, 'prs': ?prs},
      true,
    );
    final w = res['notifyWorkouts'], p = res['notifyPRs'];
    if (w is bool && p is bool) return (workouts: w, prs: p);
    throw const CoachApiException(CoachApiError.server);
  }

  /// Sends [p] to client [clientUid]; the send's id.
  Future<String> sendProgram(String clientUid, CoachProgramPayload p) async {
    final res = await _post('/api/coach/clients/${Uri.encodeComponent(clientUid)}/programs', p.toJson());
    final id = res['id'];
    if (id is String) return id;
    throw const CoachApiException(CoachApiError.server);
  }

  /// Starts send [id] for the signed-in lifter, filing its days in [folder].
  Future<AcceptedProgram> acceptProgram(String id, {required String folder}) async {
    final res = await _post(
      '/api/coach/programs/${Uri.encodeComponent(id)}/accept',
      {'folder': folder},
      false,
      true,
    );
    final programId = res['programId'], updated = res['updated'], added = res['added'];
    if (programId is String && updated is List && added is List) {
      return AcceptedProgram(
        programId: programId,
        updated: [for (final n in updated) if (n is String) n],
        added: [for (final n in added) if (n is String) n],
      );
    }
    throw const CoachApiException(CoachApiError.server);
  }

  /// Saves [p] as a template, overwriting [id] when given; the template's id.
  Future<String> saveTemplate(CoachProgramPayload p, {String? id}) async {
    final res = await _post('/api/coach/templates', {...p.toJson(), 'id': ?id});
    final saved = res['id'];
    if (saved is String) return saved;
    throw const CoachApiException(CoachApiError.server);
  }

  Future<void> deleteTemplate(String id) async {
    await _post('/api/coach/templates/${Uri.encodeComponent(id)}/delete');
  }

  /// Asks client [clientUid] for a check-in [now], sets a weekly [repeat]
  /// (Monday = 1 … Sunday = 7, [minute] of the client's local day; the server
  /// uses the zone on the client's profile and [tz] only when there is none),
  /// or clears it ([stopRepeat]); [parts] say what to include. Answers the new
  /// request's id (null without [now]) and the repeat as stored.
  ///
  /// [parts] go up only with [now] or [repeat], and must not be empty then
  /// ([ArgumentError] before any call, as for a mix of [stopRepeat] with
  /// either, or none of the three).
  Future<({String? id, CheckinRepeatInfo? repeat})> requestCheckin(
    String clientUid, {
    Set<CheckinPart> parts = const {},
    bool now = false,
    ({int weekday, int minute, String tz})? repeat,
    bool stopRepeat = false,
  }) async {
    final asks = now || repeat != null;
    if (stopRepeat ? asks : !asks) {
      throw ArgumentError('Ask now, set a repeat, or stop it: exactly one kind of call.');
    }
    if (asks && parts.isEmpty) throw ArgumentError.value(parts, 'parts', 'A check-in needs a part.');
    final body = <String, Object?>{
      if (asks) 'parts': [for (final p in CheckinPart.values) if (parts.contains(p)) p.name],
      if (now) 'now': true,
      if (repeat != null) 'repeat': {'weekday': repeat.weekday, 'minute': repeat.minute, 'tz': repeat.tz},
      if (stopRepeat) 'repeat': null,
    };
    final res = await _post('/api/coach/clients/${Uri.encodeComponent(clientUid)}/checkins', body);
    final id = res['id'], stored = res['repeat'];
    final info = CheckinRepeatInfo.tryParse(stored);
    // What the call asked for has to have come back.
    if ((now && id is! String) || (repeat != null && info == null) || (stored != null && info == null)) {
      throw const CoachApiException(CoachApiError.server);
    }
    return (id: id is String ? id : null, repeat: info);
  }

  /// Reads [pdf] into a program on the server; counted against the coach's
  /// monthly allowance only when it worked. Waits [importTimeoutFor] the
  /// upload.
  Future<ImportedPlan> importPlan(Uint8List pdf) async {
    final data = base64Encode(pdf);
    final res = await _post('/api/coach/import', {'pdf': data}, false, false, importTimeoutFor(data.length));
    final program = res['program'];
    if (program is Map<String, Object?>) {
      try {
        return ImportedPlan.fromJson({...program, 'used': res['used'], 'allowance': res['allowance']});
      } on FormatException {
        // Below: nothing the coach can act on.
      }
    }
    throw const CoachApiException(CoachApiError.server);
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
      [Map<String, Object?>? body, bool endsLink = false, bool accepts = false, Duration wait = timeout]) async {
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
          .timeout(wait);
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
    final coded = _errorFor(json?['error'], endsLink: endsLink, accepts: accepts);
    // A 401 from in front of the function carries no code of ours.
    throw CoachApiException(
        coded == CoachApiError.server && res.statusCode == 401 ? CoachApiError.signedOut : coded);
  }

  static CoachApiError _errorFor(Object? code, {required bool endsLink, bool accepts = false}) => switch (code) {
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
        // Accepting is the client's call: the coach-voiced lines don't fit.
        'notFound' || 'notLinked' when accepts => CoachApiError.programGone,
        'backupOff' when accepts => CoachApiError.backupOffSelf,
        'notLinked' => CoachApiError.notLinked,
        'backupOff' => CoachApiError.backupOff,
        'invalidProgram' => CoachApiError.invalidProgram,
        'replaced' => CoachApiError.programReplaced,
        'tooManyTemplates' => CoachApiError.tooManyTemplates,
        'tooManyCheckins' => CoachApiError.tooManyCheckins,
        'notAPdf' => CoachApiError.notAPdf,
        'pdfTooLarge' => CoachApiError.pdfTooLarge,
        'tooManyPages' => CoachApiError.tooManyPages,
        'notAPlan' => CoachApiError.notAPlan,
        'importsUsedUp' => CoachApiError.importsUsedUp,
        'importFailed' => CoachApiError.importFailed,
        'importTimedOut' => CoachApiError.importTimedOut,
        // importOff (no model set up) is nothing the coach can act on.
        _ => CoachApiError.server,
      };
}
