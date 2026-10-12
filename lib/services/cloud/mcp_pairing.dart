import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// "Connect an AI app" (owner, 12 Oct): Claude, ChatGPT or any app that
/// takes MCP connectors reaches the lifter's routines through the app's
/// MCP server (functions/src/mcp), signing in with a pairing code from this
/// phone. Free, like Ask your AI.
abstract final class McpConnect {
  /// On once the server is deployed (docs/plan/manual-steps.md); until then
  /// Settings leaves the row out, as nothing would answer.
  static bool enabled = false;

  /// Hosting's origin, which serves the server through firebase.json's
  /// rewrites.
  static const origin = 'https://workout-tracker-csen1114.web.app';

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
      case 403:
        throw const McpPairingException(McpPairingError.backupOff);
      default:
        throw const McpPairingException(McpPairingError.other);
    }
  }
}
