import 'package:web_socket_channel/web_socket_channel.dart';

import 'exceptions.dart';

/// Opens a WebSocket in a browser, which doesn't say why one is refused.
Future<WebSocketChannel> openSocket(Uri uri, Duration timeout) async {
  final channel = WebSocketChannel.connect(uri);
  try {
    await channel.ready;
  } on Object {
    throw const EolasException(
        'Could not connect to Eolas Cloud. Check the URL, the access token and the list of allowed origins.');
  }
  return channel;
}
