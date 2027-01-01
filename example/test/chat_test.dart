import 'dart:convert';
import 'dart:io';

import 'package:eolas_chat_example/main.dart';
import 'package:eolas_workflow_sdk/eolas_workflow_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('sends a message, answers a question and shows the reply',
      (tester) async {
    HttpOverrides.global = null; // Flutter's tests have no network otherwise.
    Object? sent, answered;
    final server = (await tester
        .runAsync(() => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      void send(Map<String, Object?> message) =>
          socket.add(jsonEncode({'run_id': 1, 'workflow_id': 1, ...message}));
      send({'type': 'connected'});
      socket.listen((data) {
        final message = jsonDecode(data as String) as Map<String, dynamic>;
        if (message['type'] == 'run') {
          sent = message['input_data'];
          send({'type': 'run_started'});
          send({
            'type': 'node_text_chunk',
            'node_key': 'reply',
            'delta': 'One moment'
          });
          send({
            'type': 'node_paused',
            'node_key': 'ask',
            'message': 'Which shop?',
            'form_fields': [
              {'key': 'shop', 'label': 'Shop'}
            ]
          });
        } else {
          answered = message['input_data'];
          send({
            'type': 'node_completed',
            'node_key': 'reply',
            'output_preview': 'Until six.'
          });
          send({'type': 'workflow_completed', 'status': 'completed'});
        }
      });
    });
    final url = 'ws://127.0.0.1:${server.port}/api/wf-external/x';
    await tester.pumpWidget(MaterialApp(
        home: ChatPage(
            client: EolasWorkflowClient(url: url, accessToken: 'token'))));

    Future<void> until(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(finder, findsOneWidget);
    }

    await tester.enterText(find.byType(TextField), 'Open today?');
    await tester.tap(find.byTooltip('Send'));
    await until(find.text('Which shop?'));
    expect(find.text('One moment'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Galway');
    await tester.tap(find.text('Answer'));
    await until(find.text('Until six.'));
    expect((sent, answered).toString(),
        '({message: Open today?}, {shop: Galway})');
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      // The socket says goodbye.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.runAsync(() => server.close(force: true));
  }, timeout: const Timeout(Duration(seconds: 40)));
}
