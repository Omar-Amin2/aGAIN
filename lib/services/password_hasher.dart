import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2-HMAC-SHA256, as the local sign-up of builds before P1 stored
/// passwords: never the password, only a salted, stretched hash. Nothing
/// signs in with it any more; it stays with the `users` table until P9.
class PasswordHasher {
  PasswordHasher._();

  static const iterations = 10000;
  static const keyLength = 32;

  static String newSalt() {
    final r = Random.secure();
    return base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
  }

  static String hash(String password, String salt) {
    final hmac = Hmac(sha256, utf8.encode(password));
    final saltBytes = base64Decode(salt);
    // Single block is enough since keyLength == SHA-256 output size.
    final block = Uint8List.fromList([...saltBytes, 0, 0, 0, 1]);
    var u = hmac.convert(block).bytes;
    final out = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return base64Encode(out.sublist(0, keyLength));
  }

  /// Constant-time comparison.
  static bool verify(String password, String salt, String expectedHash) {
    final a = utf8.encode(hash(password, salt));
    final b = utf8.encode(expectedHash);
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
