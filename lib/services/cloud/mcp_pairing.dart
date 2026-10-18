import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Plan with AI's "Connect an app" (owner, 12 Oct): Claude, ChatGPT or any app that
/// takes MCP connectors reaches the lifter's routines through the app's
/// MCP server (functions/src/mcp), signing in with a pairing code from this
/// phone. Pro once Pro is on sale (owner, 18 Oct; `ProFeature.aiConnect`),
/// which the server decides: it knows who connected before and stays free
/// ([McpPairingError.proRequired]). Copy & paste stays free.
abstract final class McpConnect {
  /// On since the server was deployed (13 Oct, againgym.web.app/mcp answers
  /// 401 with its OAuth metadata). Off leaves only Copy & paste in Plan with AI.
  static bool enabled = true;

  /// Hosting's origin, which serves the server through firebase.json's
  /// rewrites.
  static const origin = 'https://againgym.web.app';

  /// What the lifter pastes into the AI app as the connector's address.
  static const serverUrl = '$origin/mcp';
}

/// A pairing code for the server's sign-in page: "K7Q2-MPX4", single use.
class PairingCode {
  const PairingCode(this.code, this.expiresAt);
  final String code;
  final DateTime expiresAt;
}

enum McpPairingError {
  /// The account's backup is off: the server writes to the backed-up copy.
  backupOff,

  /// Not signed in, or the sign-in needs renewing.
  signedOut,

  /// Pro is on sale and this account has neither Pro nor a connection from
  /// before it went on sale.
  proRequired,

  /// The server couldn't check Pro just now (the store didn't answer).
  proUnknown,
  network,
  other,
}

class McpPairingException implements Exception {
  const McpPairingException(this.error);
  final McpPairingError error;

  @override
  String toString() => 'McpPairingException(${error.name})';
}

/// Asks the server for a pairing code with the lifter's ID token
/// (`POST /oauth/pair`).
class McpPairing {
  McpPairing({http.Client? client, this.origin = McpConnect.origin, DateTime Function()? clock})
      : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  final http.Client _client;
  final String origin;
  final DateTime Function() _clock;

  static const timeout = Duration(seconds: 15);

  Future<PairingCode> request(String? idToken) async {
    if (idToken == null) throw const McpPairingException(McpPairingError.signedOut);
    final http.Response res;
    try {
      res = await _client
          .post(Uri.parse('$origin/oauth/pair'), headers: {'authorization': 'Bearer $idToken'})
          .timeout(timeout);
    } on SocketException {
      throw const McpPairingException(McpPairingError.network);
    } on TimeoutException {
      throw const McpPairingException(McpPairingError.network);
    } on http.ClientException {
      throw const McpPairingException(McpPairingError.network);
    }
    switch (res.statusCode) {
      case 200:
        try {
          final body = jsonDecode(res.body) as Map<String, Object?>;
          final code = body['code'];
          final seconds = body['expires_in'];
          if (code is String && seconds is int) {
            return PairingCode(code, _clock().add(Duration(seconds: seconds)));
          }
        } on FormatException {
          // Falls through to "other".
        }
        throw const McpPairingException(McpPairingError.other);
      case 401:
        throw const McpPairingException(McpPairingError.signedOut);
      case 402:
        throw const McpPairingException(McpPairingError.proRequired);
      case 403:
        throw const McpPairingException(McpPairingError.backupOff);
      // Only the server's own 503 says so: Google's front end has its own.
      case 503 when _error(res.body) == 'pro_unknown':
        throw const McpPairingException(McpPairingError.proUnknown);
      default:
        throw const McpPairingException(McpPairingError.other);
    }
  }

  /// An OAuth error body's `error`, or null.
  static String? _error(String body) {
    try {
      final v = jsonDecode(body);
      return v is Map && v['error'] is String ? v['error'] as String : null;
    } on FormatException {
      return null;
    }
  }
}
