import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'connect_web.dart' if (dart.library.io) 'connect_io.dart';
import 'events.dart';
import 'exceptions.dart';
import 'models.dart';
import 'token.dart';
import 'voice.dart';

/// This SDK's version, the same as in pubspec.yaml. Eolas Cloud shows it in Run History, next to the run.
const _version = '1.0.3';

/// A live connection to one Eolas Cloud workflow.
///
/// It connects when you start a run, and again when the connection was lost since.
/// Keep one client for as long as you need it, then [close] it.
class EolasWorkflowClient {
  /// Creates a client. [url] is the one in the workflow's **Workflow SDK** step.
  ///
  /// Say how it may connect with one of these:
  ///
  /// - [getAccessToken]: asks *your* server for a new token, for every connection. For apps.
  /// - [accessToken]: a token you already have. It works for one connection.
  /// - [secret]: **only on your own server**. Anybody can read what's inside an app.
  EolasWorkflowClient({
    required String url,
    Future<String> Function()? getAccessToken,
    String? accessToken,
    String? secret,
    this.timeout = const Duration(seconds: 15),
  })  : _uri = _parse(url),
        _getAccessToken = getAccessToken,
        _accessToken = accessToken,
        _secret = secret {
    if ([getAccessToken, accessToken, secret].nonNulls.length != 1 ||
        secret == '' ||
        accessToken == '') {
      throw ArgumentError('Pass one of getAccessToken, accessToken and secret');
    }
  }

  /// How long connecting and starting a run may take.
  final Duration timeout;

  final Uri _uri;
  final Future<String> Function()? _getAccessToken;
  final String? _secret;
  String? _accessToken;

  WorkflowInfo? _info;
  WebSocketChannel? _channel;
  Future<WorkflowInfo>? _connecting;
  final _starting = Queue<_Starting>();
  final _runs = <int, WorkflowRun>{};
  WorkflowRun? _latest;
  int _generation = 0;

  /// The workflow, while connected.
  WorkflowInfo? get info => _info;

  /// Whether the connection is open.
  bool get connected => _info != null;

  static Uri _parse(String url) {
    final uri = Uri.tryParse(url.trim());
    final parts =
        uri?.pathSegments.where((part) => part.isNotEmpty).toList() ?? const [];
    final scheme = const {
      'http': 'ws',
      'https': 'wss',
      'ws': 'ws',
      'wss': 'wss'
    }[uri?.scheme];
    if (uri == null ||
        uri.host.isEmpty ||
        scheme == null ||
        parts.length < 3 ||
        parts[parts.length - 2] != 'wf-external' ||
        parts[parts.length - 3] != 'api') {
      // Without the URL: it could be a webhook's, which is a password.
      throw ArgumentError(
          'The url must look like wss://api.eolas.cloud/api/wf-external/<public token>');
    }
    // eolas.cloud is always encrypted.
    return Uri(
        scheme: isEolasCloud(uri) ? 'wss' : scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        pathSegments: parts);
  }

  /// Opens the connection. [run] does it for you.
  ///
  /// Throws an [EolasException] when Eolas Cloud can't be reached or refuses.
  Future<WorkflowInfo> connect() {
    final info = _info;
    if (info != null) return Future.value(info);
    return _connecting ??= _connect().whenComplete(() => _connecting = null);
  }

  Future<WorkflowInfo> _connect() async {
    final generation = ++_generation;
    for (var attempt = 1;; attempt++) {
      final token = await _token();
      final WebSocketChannel channel;
      try {
        final opening = openSocket(
            _uri.replace(
                queryParameters: {'t': token, 'client': 'dart/$_version'}),
            timeout);
        channel = await opening.timeout(timeout, onTimeout: () {
          opening.then((late) => late.sink.close(), onError: (_) {}).ignore();
          throw const EolasException('Eolas Cloud did not answer in time.');
        });
      } on EolasException catch (error) {
        // Two tokens made in the same second can be equal, and each works once.
        if (_secret != null && error.httpStatus == 403 && attempt < 3) continue;
        rethrow;
      }
      if (generation != _generation) {
        channel.sink.close().ignore();
        throw const EolasException('The client was closed.');
      }
      return _greet(channel);
    }
  }

  Future<String> _token() async {
    final secret = _secret, get = _getAccessToken;
    if (secret != null) {
      return createAccessToken(_uri.pathSegments.last, secret,
          lifetime: Duration(seconds: 60 + Random().nextInt(600)));
    }
    if (get != null) return get();
    final token = _accessToken;
    if (token == null) {
      throw const EolasException(
          'An accessToken works for one connection. Pass getAccessToken to connect again.');
    }
    _accessToken = null;
    return token;
  }

  Future<WorkflowInfo> _greet(WebSocketChannel channel) {
    final hello = Completer<WorkflowInfo>();
    _channel = channel;
    void ended() {
      if (!hello.isCompleted) {
        hello.completeError(
            const EolasException('Eolas Cloud closed the connection.'));
      }
      if (_channel == channel) _lost(const EolasConnectionLost());
    }

    channel.stream.listen((data) {
      if (_channel != channel || data is! String) return;
      try {
        final Object? message = jsonDecode(data);
        if (message is! Map<String, dynamic>) return;
        if (message['type'] == 'connected') {
          final info = _info = WorkflowInfo.fromJson(message);
          if (!hello.isCompleted) hello.complete(info);
        } else if (_info != null) {
          _handle(message);
        }
      } on Object {
        // A message that makes no sense is skipped. An error here would stop a whole server.
      }
    }, onError: (_) => ended(), onDone: ended);
    return hello.future.timeout(timeout, onTimeout: () {
      close();
      throw const EolasException('Eolas Cloud did not answer in time.');
    });
  }

  /// Starts a run. Listen to its events, and await its `done`.
  ///
  /// [inputs] become `{{input.<key>}}` in the workflow. Throws an [EolasException] when Eolas Cloud
  /// refuses it, for instance because your credits ran out.
  Future<WorkflowRun> run([Map<String, Object?> inputs = const {}]) async {
    final text = jsonEncode({'type': 'run', 'input_data': inputs});
    await connect();
    final starting = _Starting();
    _starting.add(starting);
    _sendText(text);
    return starting.run.future.timeout(timeout, onTimeout: () {
      starting.abandoned = true;
      throw const EolasException('Eolas Cloud did not start the run in time.');
    });
  }

  /// Starts a run and waits for its result. A run that takes longer than [timeout] is cancelled,
  /// and a [TimeoutException] is thrown.
  Future<RunResult> runAndWait(
      [Map<String, Object?> inputs = const {},
      Duration timeout = const Duration(minutes: 5)]) async {
    final run = await this.run(inputs);
    run._events.stream.listen(null); // Nobody will read them.
    return run.done.timeout(timeout, onTimeout: () {
      if (_runs[run.id] == run) run.cancel();
      throw TimeoutException('The run did not finish in time.', timeout);
    });
  }

  /// Closes the connection. Runs go on in Eolas Cloud, but are no longer followed.
  void close() {
    _generation++;
    final channel = _channel;
    _lost(const EolasConnectionLost('The client was closed.'));
    channel?.sink.close().ignore();
  }

  void _lost(EolasConnectionLost reason) {
    _channel = _info = _latest = null;
    final starting = [..._starting], runs = [..._runs.values];
    _starting.clear();
    _runs.clear();
    for (final one in starting) {
      if (!one.abandoned) one.run.completeError(reason);
    }
    for (final run in runs) {
      run._leave(reason);
    }
  }

  void _sendText(String text) {
    final channel = _channel;
    if (channel == null) throw const EolasConnectionLost();
    channel.sink.add(text);
  }

  void _handle(Map<String, dynamic> message) {
    final type = message['type'], id = message['run_id'];
    if (type == 'run_started' && id is int) {
      final starting = _starting.isEmpty ? null : _starting.removeFirst();
      if (starting == null) return;
      final run = _runs[id] = WorkflowRun._(this, id);
      if (starting.abandoned) {
        run.cancel();
        _runs.remove(id);
        return;
      }
      _latest = run;
      starting.run.complete(run);
    } else if (type == 'error') {
      final reason =
          asText(message['message'] ?? 'Eolas Cloud reported an error.');
      if (id == null && _starting.isNotEmpty) {
        final starting = _starting.removeFirst();
        if (!starting.abandoned) {
          starting.run.completeError(EolasException(reason));
        }
      } else {
        (id == null ? _latest : _runs[id])?._refused(reason);
      }
    } else if (message['workflow_id'] == null ||
        message['workflow_id'] == _info?.workflowId) {
      // Runs of sub-workflows report here too, under their own workflow.
      _runs[id]?._handle(message);
    }
  }
}

class _Starting {
  final run = Completer<WorkflowRun>();
  bool abandoned = false;
}

/// One run of a workflow.
class WorkflowRun {
  WorkflowRun._(this._client, this.id) {
    _done.future.ignore(); // Whoever awaits it still gets the error.
  }

  final EolasWorkflowClient _client;
  final _events = StreamController<RunEvent>();
  final _done = Completer<RunResult>();
  final _nodes = <String, NodeState>{};
  final _outputs = <String, String>{};
  RunStatus _status = RunStatus.running;
  VoiceSession? _voice;

  /// The run's number, as in the Eolas Cloud app.
  final int id;

  /// Where the run is.
  RunStatus get status => _status;

  /// What is known of each step, by its key.
  Map<String, NodeState> get nodes => Map.unmodifiable(_nodes);

  /// What happens in the run, from its start: events are kept until you listen. One listener;
  /// use `asBroadcastStream()` for more. It ends with the run, or when the connection is lost.
  Stream<RunEvent> get events => _events.stream;

  /// The result, when the run has ended. Fails with [EolasConnectionLost] when the connection
  /// ended first.
  Future<RunResult> get done => _done.future;

  /// Answers a step that waits for a person, or says that speech was played.
  void resume(String nodeKey, [Map<String, Object?> answers = const {}]) =>
      _send('resume', {'node_key': nodeKey, 'input_data': answers});

  /// Answers a step that asks for files, by their names.
  void sendFiles(String nodeKey, Map<String, Uint8List> files) =>
      resume(nodeKey, {
        'files': [
          for (final MapEntry(:key, :value) in files.entries)
            {'name': key, 'data': base64Encode(value)},
        ],
      });

  /// Gives a Speech to Text step its recording: a WebM, Ogg, WAV, MP3, MP4 or FLAC file.
  void sendRecording(String nodeKey, Uint8List audio,
          {required String mimeType}) =>
      _send('stt_audio', {
        'node_key': nodeKey,
        'audio_b64': base64Encode(audio),
        'mime_type': mimeType
      });

  /// Stops the run.
  void cancel() => _send('cancel');

  void _send(String type, [Map<String, Object?> fields = const {}]) {
    if (_client._runs[id] != this) {
      if (_status.index > RunStatus.paused.index) {
        return; // It ended: too late to matter.
      }
      throw const EolasConnectionLost();
    }
    _client._sendText(jsonEncode({'type': type, 'run_id': id, ...fields}));
  }

  void _emit(RunEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _setNode(NodeState node) {
    _nodes.remove(node.key); // Keeps the steps in the order they finished.
    _nodes[node.key] = node;
    _emit(NodeChanged(node));
  }

  void _refused(String message) {
    _voice?.refused(message);
    _emit(RequestRefused(message));
  }

  void _leave(EolasConnectionLost reason) {
    if (_done.isCompleted) return;
    _voice?.finish();
    _done.completeError(reason);
    _events.close().ignore();
  }

  void _handle(Map<String, dynamic> message) {
    final key = asText(message['node_key']), type = asText(message['type']);
    final voice = _voice;
    if (voice != null && voice.nodeKey == key && voice.handle(message)) {
      if (voice.ended) _voice = null;
      return;
    }
    switch (type) {
      case 'node_started':
        _setNode(NodeState(key, NodeStatus.running));
      case 'node_completed':
        final output = _outputs[key] = asText(message['output_preview']);
        _setNode(NodeState(key, NodeStatus.completed, output: output));
      case 'node_failed':
        _setNode(
            NodeState(key, NodeStatus.failed, error: asText(message['error'])));
      case 'node_skipped':
        _setNode(NodeState(key, NodeStatus.skipped));
      case 'node_paused':
        _setNode(NodeState(key, NodeStatus.paused));
        final fields = message['form_fields'],
            files = message['required_files'];
        _emit(InputRequested(
          nodeKey: key,
          message: asText(message['message']),
          fields: [
            if (fields is List) ...fields.whereType<Map<String, dynamic>>()
          ],
          type:
              asText(message['pause_type'] ?? message['node_type'] ?? 'human'),
          requiredFiles: [if (files is List) ...files.map(asText)],
        ));
      case 'node_stt':
        _emit(RecordingRequested(key,
            autoRecord: message['auto_record'] == true));
      case 'stt_result':
        _emit(RecordingTranscribed(key, asText(message['text'])));
      case 'node_tts':
        _emit(SpeechStarted(key, asText(message['text']),
            autoPlay: message['auto_play'] != false,
            requireConfirmation: message['require_confirmation'] == true));
      case 'node_event'
          when message['stream'] == 'audio' && message['node_type'] == 'tts':
        _emit(SpeechAudio(key, decodeBase64(message['payload_b64']),
            sampleRate: asSampleRate(message['sample_rate'], 22050),
            format: asText(message['audio_format'] ?? 'raw'),
            sequence: asInt(message['seq'], 0)));
      case 'node_text_chunk':
        _emit(TextChunk(key, asText(message['delta'])));
      case 'node_file_preview':
        _emit(FileShown(key,
            filename: asText(message['filename']),
            mimeType: asText(message['mime_type']),
            data: decodeBase64(message['file_data'])));
      case 'node_realtime_speech':
        final config = message['config'], uri = _client._uri;
        final binary =
            !uri.host.endsWith('.eolas.cloud') || uri.host == 'api.eolas.cloud';
        final session = _voice = VoiceSession.internal(
          key,
          config is Map<String, dynamic> ? config : const {},
          (type, [fields = const {}]) =>
              _send(type, {'node_key': key, ...fields}),
          binary ? (bytes) => _client._channel?.sink.add(bytes) : null,
          _emit,
          _client.timeout,
        );
        _emit(VoiceStarted(session));
      case 'workflow_paused':
        _status = RunStatus.paused;
        _emit(const RunPaused());
      case 'workflow_resumed':
        _status = RunStatus.running;
        _emit(const RunResumed());
      case 'workflow_completed' || 'workflow_cancelled':
        _finish(message);
      default:
        _emit(OtherEvent(type, message));
    }
  }

  void _finish(Map<String, dynamic> message) {
    _voice?.finish();
    _voice = null;
    _status = message['type'] == 'workflow_cancelled' ||
            message['status'] == 'cancelled'
        ? RunStatus.cancelled
        : (message['status'] == 'failed'
            ? RunStatus.failed
            : RunStatus.completed);
    final outputs = message['outputs'];
    if (outputs is Map<String, dynamic>) {
      // Complete, where the steps' events may be shortened.
      outputs.forEach((key, value) => _outputs[key] = asText(value));
    }
    var error = asText(message['error']);
    if (error.isEmpty && _status == RunStatus.failed) {
      // Eolas Cloud said it when the step failed.
      error = _nodes.values
          .map((node) => node.error ?? '')
          .firstWhere((text) => text.isNotEmpty, orElse: () => '');
    }
    final result = RunResult(
      runId: id,
      status: _status,
      outputs: Map.unmodifiable(_outputs),
      finalOutput: _nodes.values
          .where((node) => node.status == NodeStatus.completed)
          .map((node) => _outputs[node.key] ?? '')
          .lastWhere((text) => text.isNotEmpty, orElse: () => ''),
      error: error.isEmpty ? null : error,
    );
    _client._runs.remove(id);
    if (_client._latest == this) _client._latest = null;
    _done.complete(result);
    _emit(RunFinished(result));
    _events.close().ignore();
  }
}
