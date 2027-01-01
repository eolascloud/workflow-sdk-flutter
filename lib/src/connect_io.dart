import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'exceptions.dart';

/// Opens a WebSocket on phones, computers and servers.
Future<WebSocketChannel> openSocket(Uri uri, Duration timeout) async {
  try {
    final client = HttpClient()..connectionTimeout = timeout;
    // The pings notice a connection that died silently, as they do on phones.
    final socket = await WebSocket.connect(uri.toString(),
        customClient: client, compression: CompressionOptions.compressionOff);
    return IOWebSocketChannel(
        socket..pingInterval = const Duration(seconds: 20));
  } on WebSocketException catch (error) {
    throw EolasException(
        _reasons[error.httpStatusCode] ??
            'Eolas Cloud did not accept the connection.',
        httpStatus: error.httpStatusCode == 101 ? null : error.httpStatusCode);
  } on HttpException catch (error) {
    throw EolasException(
        'Could not reach Eolas Cloud: ${error.message}'); // Its text has the URL, with the token.
  } on IOException catch (error) {
    throw EolasException('Could not reach Eolas Cloud: $error');
  }
}

const _reasons = {
  401: 'The secret is wrong, or the access token has expired.',
  403:
      'Eolas Cloud refused the connection: the access token was already used, or this address is not allowed.',
  404: 'There is no workflow with this URL.',
  429: 'Too many connections. Try again in a minute.',
};
