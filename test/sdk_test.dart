@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:eolas_workflow_sdk/eolas_workflow_sdk.dart';
import 'package:test/test.dart';

/// The version in pubspec.yaml, which the SDK must send as its own.
final packageVersion = RegExp(r'^version: (.+)$', multiLine: true)
    .firstMatch(File('pubspec.yaml').readAsStringSync())![1];

/// A stand-in for Eolas Cloud. [answer] gets each message and a function that sends one back.
Future<String> eolas(
    void Function(Map<String, dynamic> message,
            void Function(Map<String, Object?>) send)
        answer) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    if (request.uri.queryParameters['t'] != 'token') {
      request.response.statusCode = 401;
      return request.response.close();
    }
    expect(request.uri.queryParameters['client'], 'dart/$packageVersion');
    final socket = await WebSocketTransformer.upgrade(request);
    void send(Map<String, Object?> message) =>
        socket.add(jsonEncode({'workflow_id': 5, ...message}));
    send({
      'type': 'connected',
      'workflow_title': 'Shop',
      'input_schema': [
        {'key': 'question', 'label': 'Question', 'required': true}
      ]
    });
    socket.listen((data) =>
        answer(jsonDecode(data as String) as Map<String, dynamic>, send));
  });
  return 'ws://127.0.0.1:${server.port}/api/wf-external/public';
}

EolasWorkflowClient connectTo(String url) {
  final client = EolasWorkflowClient(
      url: url,
      getAccessToken: () async => 'token',
      timeout: const Duration(milliseconds: 500));
  addTearDown(client.close);
  return client;
}

void main() {
  test('follows a run, asks and answers', () async {
    final client = connectTo(await eolas((message, send) {
      switch (message['type']) {
        case 'run':
          expect(message['input_data'], {'question': 'Open today?'});
          send({'type': 'run_started', 'run_id': 9});
          send({
            'type': 'node_text_chunk',
            'run_id': 9,
            'node_key': 'reply',
            'delta': 'Yes'
          });
          send({
            'type': 'node_text_chunk',
            'run_id': 8,
            'node_key': 'reply',
            'delta': 'another run'
          });
          send({
            'type': 'node_paused',
            'run_id': 9,
            'node_key': 'ok',
            'message': 'Send it?',
            'form_fields': [
              {'key': 'decision'}
            ]
          });
        case 'resume':
          expect(message, containsPair('input_data', {'decision': 'yes'}));
          send({
            'type': 'node_completed',
            'run_id': 9,
            'node_key': 'reply',
            'output_preview': 'Yes…'
          });
          send({'type': 'brand_new', 'run_id': 9});
          send({
            'type': 'workflow_completed',
            'run_id': 9,
            'status': 'completed',
            'outputs': {'reply': 'Yes, until six.'}
          });
      }
    }));
    expect((await client.connect()).inputs.single.required, isTrue);
    final run = await client.run({'question': 'Open today?'});
    final text = StringBuffer(), others = <String>[];
    await for (final event in run.events) {
      switch (event) {
        case TextChunk(:final delta):
          text.write(delta);
        case InputRequested(:final nodeKey, :final message):
          expect(message, 'Send it?');
          run.resume(nodeKey, {'decision': 'yes'});
        case OtherEvent(:final type):
          others.add(type);
        default:
      }
    }
    expect((text.toString(), others.single), ('Yes', 'brand_new'));
    expect((await run.done).finalOutput, 'Yes, until six.');
  });

  test(
      'a run that starts too late is cancelled, and is not taken for the next one',
      () async {
    var id = 0;
    final cancelled = <Object?>[];
    final client = connectTo(await eolas((message, send) {
      if (message['type'] == 'cancel') cancelled.add(message['run_id']);
      if (message['type'] != 'run') return;
      final run = ++id;
      Timer(Duration(milliseconds: run == 1 ? 650 : 0), () {
        send({'type': 'run_started', 'run_id': run});
        if (run == 2) {
          send({
            'type': 'workflow_completed',
            'run_id': 2,
            'status': 'completed'
          });
        }
      });
    }));
    await expectLater(client.run(), throwsA(isA<EolasException>()));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect((await client.runAndWait()).runId, 2);
    expect(cancelled, [1]);
  });

  test('says why it was refused', () async {
    final url = await eolas((_, __) {});
    await expectLater(
        EolasWorkflowClient(url: url, accessToken: 'wrong').connect(),
        throwsA(isA<EolasException>()
            .having((e) => e.httpStatus, 'httpStatus', 401)));
  });

  test('checks what you pass', () {
    expect(() => EolasWorkflowClient(url: 'https://eolas.cloud', secret: 's'),
        throwsArgumentError);
    expect(
        () =>
            EolasWorkflowClient(url: 'wss://api.eolas.cloud/api/wf-external/x'),
        throwsArgumentError);
    expect(
        () => createAccessToken('p', 's', lifetime: const Duration(hours: 2)),
        throwsArgumentError);
    expect(() => triggerWebhook('file:///etc/passwd', {}), throwsArgumentError);
  });

  test('odd messages do no harm', () async {
    final client = connectTo(await eolas((message, send) {
      if (message['type'] != 'run') return;
      send({'type': 'run_started', 'run_id': 9});
      send({'type': 'node_realtime_speech', 'run_id': 9, 'node_key': 'call'});
      for (final odd in [
        null,
        -1,
        1.5,
        1 << 40,
        'x',
        <Object>[],
        {'a': 1}
      ]) {
        send({
          'type': 'connected',
          'workflow_id': 5,
          'workflow_title': odd,
          'input_schema': odd
        });
        send({
          'type': 'node_event', 'run_id': 9, 'node_key': 'say',
          'node_type': 'tts', 'stream': 'audio', //
          'sample_rate': odd, 'seq': odd, 'audio_format': odd,
          'payload_b64': odd
        });
        send({
          'type': 'node_transcript', 'run_id': 9, 'node_key': 'call', //
          'payload': {'index': odd, 'speaker': odd, 'transcript': odd}
        });
      }
      send({
        'type': 'workflow_completed', 'run_id': 9, //
        'outputs': {'a': 'fine'}
      });
    }));
    final run = await client.run();
    final events = await run.events.toList();
    expect(events.whereType<SpeechAudio>().map((event) => event.sampleRate),
        List.filled(7, 22050));
    expect(events.whereType<VoiceTranscript>(), hasLength(7));
    expect((await run.done).outputs, {'a': 'fine'});
  });

  test('never shows a token or a webhook URL', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) => socket
        .listen((_) => socket.add(utf8.encode('not HTTP at all\r\n\r\n'))));
    final client = EolasWorkflowClient(
        url: 'ws://127.0.0.1:${server.port}/api/wf-external/public',
        accessToken: 'PASSWORD');
    await expectLater(
        client.connect(),
        throwsA(isA<EolasException>()
            .having((e) => '$e', 'text', isNot(contains('PASSWORD')))));
    for (final url in [
      'http://127.0.0.1:${server.port}/PASSWORD',
      'http://127.0.0.1:1/PASSWORD'
    ]) {
      await expectLater(
          triggerWebhook(url, {}),
          throwsA(isA<EolasException>()
              .having((e) => '$e', 'text', isNot(contains('PASSWORD')))));
    }
    for (final url in [
      'ftp://x/PASSWORD',
      'https:///PASSWORD',
      'https://[/PASSWORD',
      'https://x:99999/PASSWORD',
      'PASSWORD'
    ]) {
      final safe = throwsA(isA<ArgumentError>()
          .having((e) => '$e', 'text', isNot(contains('PASSWORD'))));
      await expectLater(triggerWebhook(url, {}), safe);
      expect(() => EolasWorkflowClient(url: url, secret: 'x'), safe);
    }
  });

  test('signs tokens and webhooks', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    expect(createAccessToken('public', 'secret', now: now),
        '1700000060.own.f8896b2b012f1c9f45f3cf824894e00e04abf57444ae75972516a715afea9d39');
    expect(createAccessToken('public', 'secret', now: now, allRuns: true),
        '1700000060.5779f34164168cbb4f9c024dfce416f1619d6de4e6db9b9d6c25c9a272094822');
    expect(signWebhookBody('signing', utf8.encode('{"a":1}'), now: now),
        't=1700000000,v1=752f195484498c0468462afba223fc9456c61f2ef425afc89225b22d928493cd');
  });

  test('compact call audio', () {
    final loud = ByteData(12);
    for (final (i, sample) in [0, 1000, -1000, 32767, -32768, 5].indexed) {
      loud.setInt16(i * 2, sample, Endian.little);
    }
    final bytes = encodeMulaw16k(loud.buffer.asUint8List());
    expect(bytes, [255, 255, 128, 15]);
    expect(
        decodeMulaw16k(bytes), [0, 0, 0, 0, 0, 0, 124, 125, 44, 254, 132, 190]);
    expect(encodeMulaw16k(Uint8List(5)), isEmpty);
  });
}
