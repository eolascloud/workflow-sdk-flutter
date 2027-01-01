import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'exceptions.dart';
import 'models.dart';
import 'token.dart';

/// What Eolas Cloud answers when a webhook started a run.
class WebhookReceipt {
  /// Creates a receipt.
  const WebhookReceipt(
      {required this.status, required this.runId, required this.workflowId});

  /// `accepted`.
  final String status;

  /// The run that started.
  final int runId;

  /// Its workflow.
  final int workflowId;
}

/// Starts a run with one HTTP request, without waiting for its result.
///
/// The webhook's [url] is a password, and so is [signingSecret] (for "signed requests", Eolas Cloud
/// format): **only use this on your server**. Throws an [EolasException] with its `httpStatus`.
Future<WebhookReceipt> triggerWebhook(String url, Map<String, Object?> inputs,
    {String? signingSecret,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
    http.Client? client}) async {
  var uri = Uri.tryParse(url.trim());
  if (uri == null ||
      !(uri.isScheme('https') || uri.isScheme('http')) ||
      uri.host.isEmpty ||
      uri.port > 65535) {
    throw ArgumentError(
        'The url must look like https://api.eolas.cloud/api/webhook/<token>'); // Without the password.
  }
  if (isEolasCloud(uri)) uri = uri.replace(scheme: 'https');
  final body = utf8.encode(jsonEncode(inputs));
  final sender = client ?? http.Client();
  final http.Response response;
  try {
    response = await sender.post(uri, body: body, headers: {
      'Content-Type': 'application/json',
      ...headers,
      if (signingSecret != null)
        'X-Eolas-Signature': signWebhookBody(signingSecret, body),
    }).timeout(timeout);
  } on http.ClientException catch (error) {
    throw EolasException('Could not reach the webhook: ${error.message}');
  } on TimeoutException {
    throw const EolasException('The webhook did not answer in time.');
  } on Exception catch (error) {
    throw EolasException(
        'Could not reach the webhook: $error'); // For instance a certificate that is not valid.
  } finally {
    if (client == null) sender.close();
  }
  Object? answer;
  try {
    answer = jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    // The status says enough.
  }
  final json =
      answer is Map<String, dynamic> ? answer : const <String, dynamic>{};
  if (response.statusCode < 200 || response.statusCode > 299) {
    throw EolasException('${json['error'] ?? 'The webhook failed.'}',
        httpStatus: response.statusCode);
  }
  return WebhookReceipt(
    status: '${json['status'] ?? ''}',
    runId: asInt(json['run_id'], 0),
    workflowId: asInt(json['workflow_id'], 0),
  );
}

/// The `X-Eolas-Signature` header for a body you send yourself. Sign exactly what you send.
String signWebhookBody(String signingSecret, List<int> body, {DateTime? now}) {
  if (signingSecret.isEmpty) {
    throw ArgumentError('The signing secret is required');
  }
  final time = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  return 't=$time,v1=${hmacHex(signingSecret, [
        ...utf8.encode('$time.'),
        ...body
      ])}';
}
