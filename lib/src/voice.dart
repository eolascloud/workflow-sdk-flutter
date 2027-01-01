import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'audio.dart';
import 'events.dart';
import 'exceptions.dart';
import 'models.dart';

/// A live conversation with a Realtime Speech step.
///
/// What is said and the sound to play arrive in the run's events ([VoiceAudio],
/// [VoiceTranscript], …). All sound is mono 16-bit little-endian PCM at 24 kHz.
class VoiceSession {
  /// Used by the run.
  VoiceSession.internal(this.nodeKey, this.config, this._send, this._sendBytes,
      this._emit, this._timeout);

  /// The Realtime Speech step.
  final String nodeKey;

  /// The step's settings that Eolas Cloud shares, such as its voice.
  final Map<String, dynamic> config;

  final void Function(String type, [Map<String, Object?> fields]) _send;
  final void Function(Uint8List bytes)?
      _sendBytes; // Null where only text gets through.
  final void Function(RunEvent event) _emit;
  final Duration _timeout;

  final _ready = Completer<void>();
  final _transcript = <TranscriptTurn>[];
  final _held = BytesBuilder(); // Sound recorded before the session was ready.
  Uint8List _rest = Uint8List(0); // Samples left over by the compact format.
  bool _started = false, _compact = false, _ended = false;

  /// Whether the call is over.
  bool get ended => _ended;

  /// Everything said so far.
  List<TranscriptTurn> get transcript => List.unmodifiable(_transcript);

  /// Begins the call. Completes when Eolas Cloud is ready to listen; what you send before that is kept.
  ///
  /// With [compact] the sound takes a third of the data, for slow connections. What you
  /// send and receive stays the same.
  Future<void> start({bool compact = false}) {
    if (!_started) {
      _started = true;
      _ready.future.ignore();
      _send('realtime_audio_start', {if (compact) 'audio_format': 'mulaw16k'});
      Timer? timer;
      timer = Timer(
          _timeout, () => _fail('Eolas Cloud did not start the call in time.'));
      unawaited(_ready.future
          .then((_) => timer?.cancel(), onError: (_) => timer?.cancel()));
    }
    return _ready.future;
  }

  /// Sends sound from the microphone: mono 16-bit little-endian PCM at 24 kHz.
  void sendAudio(Uint8List pcm16) {
    if (_ended) return;
    if (!_started) throw StateError('Call start() first');
    if (!_ready.isCompleted) {
      _held.add(pcm16);
      return;
    }
    var bytes = pcm16;
    if (_compact) {
      final all = Uint8List(_rest.length + pcm16.length)
        ..setAll(0, _rest)
        ..setAll(_rest.length, pcm16);
      final usable = all.length - all.length % 6;
      _rest = all.sublist(usable);
      bytes = encodeMulaw16k(Uint8List.sublistView(all, 0, usable));
    }
    if (bytes.isEmpty) return;
    final sendBytes = _sendBytes;
    if (sendBytes != null) {
      sendBytes(bytes);
    } else {
      _send('realtime_audio_chunk', {'audio_b64': base64Encode(bytes)});
    }
  }

  /// Ends the person's turn, so the assistant answers. Not needed when the step detects it.
  void commit() => _control('realtime_audio_commit');

  /// Forgets the sound sent since the last turn.
  void clear() => _control('realtime_audio_clear');

  /// Says something in writing.
  void sendText(String text) {
    if (text.isNotEmpty) _control('realtime_text', {'text': text});
  }

  /// Stops the assistant's answer. [played] is how much of it the person heard.
  void interrupt({Duration? played}) => _control('realtime_interrupt',
      {if (played != null) 'played_ms': played.inMilliseconds});

  /// Hangs up. The run goes on with the transcript.
  void end() => _control('realtime_end');

  void _control(String type, [Map<String, Object?> fields = const {}]) {
    if (!_ended) _send(type, fields);
  }

  void _fail(String message) {
    if (_started && !_ready.isCompleted) {
      _ready.completeError(EolasException(message));
    }
  }

  /// Used by the run. Whether the refusal was about this call.
  void refused(String message) {
    if (message.contains('realtime session')) _fail(message);
  }

  /// Used by the run.
  void finish() {
    if (_ended) return;
    _ended = true;
    _fail('The call ended before it began.');
    _emit(VoiceEnded(transcript));
  }

  /// Used by the run. Whether [message] belonged to the call.
  bool handle(Map<String, dynamic> message) {
    switch (message['type']) {
      case 'realtime_ready':
        _compact = message['audio_format'] == 'mulaw16k';
        if (_started && !_ready.isCompleted) {
          _ready.complete();
          final held = _held.takeBytes();
          if (held.isNotEmpty) sendAudio(held);
        }
      case 'node_data'
          when message['stream'] == 'audio' &&
              message['node_type'] == 'realtime_speech':
        final data = decodeBase64(message['payload_b64']);
        if (data.isNotEmpty) {
          final compact = message['audio_format'] == 'mulaw';
          _emit(VoiceAudio(compact ? decodeMulaw16k(data) : data,
              sampleRate: compact
                  ? 24000
                  : asSampleRate(message['sample_rate'], 24000)));
        }
      case 'node_transcript':
        final said = message['payload'];
        if (said is Map<String, dynamic>) {
          final turn = TranscriptTurn(
            index: asInt(said['index'], _transcript.length),
            fromUser: said['speaker'] == 'user',
            text: asText(said['transcript']),
            delta: asText(said['delta']),
          );
          final at =
              _transcript.indexWhere((other) => other.index == turn.index);
          at < 0 ? _transcript.add(turn) : _transcript[at] = turn;
          _emit(VoiceTranscript(turn));
        }
      case 'node_realtime_input_speech_start':
        _emit(const VoiceUserSpeaking());
      case 'node_realtime_output_speech_start':
        _emit(const VoiceReplyStarted());
      case 'node_realtime_output_speech_end':
        _emit(VoiceReplyEnded(interrupted: message['interrupted'] == true));
      case 'node_realtime_tool' || 'node_realtime_stop':
        _emit(VoiceToolUsed(
            asText(message['function']), asText(message['result'])));
      case 'node_realtime_timeout':
        _emit(const VoiceTimedOut());
      case 'node_realtime_session_end':
        finish();
      default:
        return false;
    }
    return true;
  }
}

/// Bytes from base64, or none when it isn't.
Uint8List decodeBase64(Object? text) {
  try {
    return text is String ? base64Decode(text) : Uint8List(0);
  } on FormatException {
    return Uint8List(0);
  }
}
