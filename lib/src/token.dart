import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Signs a one-time access token. **Only on your server**: it needs the workflow's secret,
/// and anybody can read what's inside an app.
///
/// Whoever connects with it sees and controls only the runs they start. With
/// `allRuns: true` they see every run of the workflow: only for your own dashboards.
/// [lifetime] is one second to one hour.
String createAccessToken(String publicToken, String secret,
    {Duration lifetime = const Duration(seconds: 60),
    bool allRuns = false,
    DateTime? now}) {
  if (publicToken.isEmpty || secret.isEmpty) {
    throw ArgumentError('The public token and the secret are required');
  }
  if (lifetime.inSeconds < 1 || lifetime.inSeconds > 3600) {
    throw ArgumentError.value(
        lifetime, 'lifetime', 'Must be from one second to one hour');
  }
  final expiry = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 +
      lifetime.inSeconds;
  final signature = hmacHex(
      secret, utf8.encode('$publicToken:$expiry${allRuns ? '' : ':own'}'));
  return allRuns ? '$expiry.$signature' : '$expiry.own.$signature';
}

/// Whether [uri] is on eolas.cloud, where every connection is encrypted.
bool isEolasCloud(Uri uri) =>
    uri.host == 'eolas.cloud' || uri.host.endsWith('.eolas.cloud');

/// HMAC-SHA256 as hexadecimal text.
String hmacHex(String secret, List<int> message) =>
    Hmac(sha256, utf8.encode(secret)).convert(message).toString();
