import 'dart:typed_data';

import 'models.dart';
import 'voice.dart';

/// Something that happened in a run. See the subclasses.
sealed class RunEvent {
  /// Creates an event.
  const RunEvent();
}

/// A step started, finished, failed, was skipped or paused.
class NodeChanged extends RunEvent {
  /// Creates an event.
  const NodeChanged(this.node);

  /// The step as it is now.
  final NodeState node;
}

/// An AI agent wrote some more text.
class TextChunk extends RunEvent {
  /// Creates an event.
  const TextChunk(this.nodeKey, this.delta);

  /// The step that writes.
  final String nodeKey;

  /// The new piece of text.
  final String delta;
}

/// The run waits for a person. Answer with `run.resume()`, or `run.sendFiles()` when [wantsFiles].
class InputRequested extends RunEvent {
  /// Creates an event.
  const InputRequested(
      {required this.nodeKey,
      required this.message,
      required this.fields,
      required this.type,
      required this.requiredFiles});

  /// The step that waits.
  final String nodeKey;

  /// What to ask.
  final String message;

  /// The fields of the form. Each has at least a `key`: use it in your answer.
  final List<Map<String, dynamic>> fields;

  /// `human` for a form, `files_upload` for files.
  final String type;

  /// The names of the files it asks for.
  final List<String> requiredFiles;

  /// Whether to answer with files.
  bool get wantsFiles => type == 'files_upload';
}

/// A Speech to Text step waits for a recording. Answer with `run.sendRecording()`.
class RecordingRequested extends RunEvent {
  /// Creates an event.
  const RecordingRequested(this.nodeKey, {this.autoRecord = false});

  /// The step that waits.
  final String nodeKey;

  /// Whether the workflow would like you to start recording at once.
  final bool autoRecord;
}

/// Eolas Cloud wrote down a recording you sent.
class RecordingTranscribed extends RunEvent {
  /// Creates an event.
  const RecordingTranscribed(this.nodeKey, this.text);

  /// The Speech to Text step.
  final String nodeKey;

  /// What was said.
  final String text;
}

/// A Text to Speech step speaks. Its sound follows as [SpeechAudio].
class SpeechStarted extends RunEvent {
  /// Creates an event.
  const SpeechStarted(this.nodeKey, this.text,
      {required this.autoPlay, required this.requireConfirmation});

  /// The Text to Speech step.
  final String nodeKey;

  /// What it says.
  final String text;

  /// Whether to play it without asking.
  final bool autoPlay;

  /// Whether the run waits until you `run.resume(nodeKey)`, two minutes at most.
  final bool requireConfirmation;
}

/// A piece of a Text to Speech step's sound.
class SpeechAudio extends RunEvent {
  /// Creates an event.
  const SpeechAudio(this.nodeKey, this.data,
      {required this.sampleRate, required this.format, required this.sequence});

  /// The Text to Speech step.
  final String nodeKey;

  /// The sound.
  final Uint8List data;

  /// Samples per second.
  final int sampleRate;

  /// `raw` is mono 16-bit PCM.
  final String format;

  /// Its place among the pieces.
  final int sequence;
}

/// A File Preview step shows a file.
class FileShown extends RunEvent {
  /// Creates an event.
  const FileShown(this.nodeKey,
      {required this.filename, required this.mimeType, required this.data});

  /// The File Preview step.
  final String nodeKey;

  /// The name the workflow gave it. Don't use it as a path.
  final String filename;

  /// For instance `image/png`.
  final String mimeType;

  /// The file.
  final Uint8List data;
}

/// A Realtime Speech step is ready for a live call. Begin with `session.start()`.
class VoiceStarted extends RunEvent {
  /// Creates an event.
  const VoiceStarted(this.session);

  /// The call.
  final VoiceSession session;
}

/// Sound to play in a live call: mono 16-bit little-endian PCM.
class VoiceAudio extends RunEvent {
  /// Creates an event.
  const VoiceAudio(this.data, {required this.sampleRate});

  /// The sound.
  final Uint8List data;

  /// Samples per second, usually 24000.
  final int sampleRate;
}

/// Something was said in a live call.
class VoiceTranscript extends RunEvent {
  /// Creates an event.
  const VoiceTranscript(this.turn);

  /// The turn as it is now.
  final TranscriptTurn turn;
}

/// The person started to talk in a live call: stop playing the assistant's sound.
class VoiceUserSpeaking extends RunEvent {
  /// Creates an event.
  const VoiceUserSpeaking();
}

/// The assistant started to answer in a live call.
class VoiceReplyStarted extends RunEvent {
  /// Creates an event.
  const VoiceReplyStarted();
}

/// The assistant's answer in a live call is complete.
class VoiceReplyEnded extends RunEvent {
  /// Creates an event.
  const VoiceReplyEnded({required this.interrupted});

  /// Whether the person cut it short.
  final bool interrupted;
}

/// The assistant used one of the workflow's functions during a live call.
class VoiceToolUsed extends RunEvent {
  /// Creates an event.
  const VoiceToolUsed(this.name, this.result);

  /// The function.
  final String name;

  /// What it returned.
  final String result;
}

/// A live call ended because nobody spoke or its time was up.
class VoiceTimedOut extends RunEvent {
  /// Creates an event.
  const VoiceTimedOut();
}

/// A live call ended. The run goes on with the transcript as the step's output.
class VoiceEnded extends RunEvent {
  /// Creates an event.
  const VoiceEnded(this.transcript);

  /// Everything that was said.
  final List<TranscriptTurn> transcript;
}

/// The run was paused from the Eolas Cloud app.
class RunPaused extends RunEvent {
  /// Creates an event.
  const RunPaused();
}

/// The run goes on after a pause.
class RunResumed extends RunEvent {
  /// Creates an event.
  const RunResumed();
}

/// The run ended. It is always the last event.
class RunFinished extends RunEvent {
  /// Creates an event.
  const RunFinished(this.result);

  /// How it ended.
  final RunResult result;
}

/// Eolas Cloud refused something you sent. The run goes on.
class RequestRefused extends RunEvent {
  /// Creates an event.
  const RequestRefused(this.message);

  /// Why.
  final String message;
}

/// A message this version of the SDK has no event for.
class OtherEvent extends RunEvent {
  /// Creates an event.
  const OtherEvent(this.type, this.raw);

  /// The message's type.
  final String type;

  /// The message as Eolas Cloud sent it.
  final Map<String, dynamic> raw;
}
