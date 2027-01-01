import 'dart:convert';

/// The workflow a client is connected to.
class WorkflowInfo {
  /// Reads what Eolas Cloud says when a connection opens.
  WorkflowInfo.fromJson(Map<String, dynamic> json)
      : workflowId = asInt(json['workflow_id'], 0),
        title = asText(json['workflow_title']),
        inputs = [
          if (json['input_schema'] case final List<dynamic> fields)
            for (final field in fields.whereType<Map<String, dynamic>>())
              InputField.fromJson(field),
        ];

  /// The workflow's number.
  final int workflowId;

  /// The workflow's name.
  final String title;

  /// The inputs the workflow declares. Empty for visitors.
  final List<InputField> inputs;
}

/// One declared input of a workflow.
class InputField {
  /// Reads one field of the input schema.
  InputField.fromJson(this.raw)
      : key = '${raw['key'] ?? ''}',
        label = '${raw['label'] ?? raw['key'] ?? ''}',
        type = '${raw['type'] ?? 'text'}',
        required = raw['required'] == true,
        defaultValue = raw['default'];

  /// The name to use in the inputs of a run.
  final String key;

  /// What to show people.
  final String label;

  /// For instance `text`, `number` or `boolean`.
  final String type;

  /// Whether the workflow needs it.
  final bool required;

  /// Used when you leave the input out.
  final Object? defaultValue;

  /// The field as Eolas Cloud sent it.
  final Map<String, dynamic> raw;
}

/// Where a step is.
enum NodeStatus {
  /// It is working.
  running,

  /// It is done.
  completed,

  /// It failed. The workflow may still handle that and go on.
  failed,

  /// The run took another path.
  skipped,

  /// It waits for an answer.
  paused,
}

/// What is known of one step of a run.
class NodeState {
  /// Creates a state.
  const NodeState(this.key, this.status, {this.output = '', this.error});

  /// The step's key, as shown in the workflow editor.
  final String key;

  /// Where the step is.
  final NodeStatus status;

  /// The first 300 characters of its output. The run's result has all of it.
  final String output;

  /// Why it failed.
  final String? error;
}

/// Where a run is.
enum RunStatus {
  /// It is working.
  running,

  /// It was paused from the Eolas Cloud app.
  paused,

  /// It reached the end.
  completed,

  /// A step failed.
  failed,

  /// Somebody stopped it.
  cancelled,
}

/// How a run ended.
class RunResult {
  /// Creates a result.
  const RunResult(
      {required this.runId,
      required this.status,
      required this.outputs,
      required this.finalOutput,
      this.error});

  /// The run's number, as in the Eolas Cloud app.
  final int runId;

  /// [RunStatus.completed], [RunStatus.failed] or [RunStatus.cancelled].
  final RunStatus status;

  /// Each step's output, by its key.
  final Map<String, String> outputs;

  /// The output of the last step that produced one.
  final String finalOutput;

  /// Why it failed, when Eolas Cloud said so.
  final String? error;

  /// Whether the run reached the end.
  bool get ok => status == RunStatus.completed;
}

/// Something that was said in a live call.
class TranscriptTurn {
  /// Creates a turn.
  const TranscriptTurn(
      {required this.index,
      required this.fromUser,
      required this.text,
      this.delta = ''});

  /// Its place in the conversation. A turn that grows keeps its index.
  final int index;

  /// Whether the person said it, and not the assistant.
  final bool fromUser;

  /// Everything said in this turn so far.
  final String text;

  /// What was added just now.
  final String delta;
}

/// An output as text: Eolas Cloud sends text, but never trust that a value is.
String asText(Object? value) =>
    value is String ? value : (value == null ? '' : jsonEncode(value));

/// A whole number, or [otherwise] when Eolas Cloud sent something else.
int asInt(Object? value, int otherwise) =>
    value is num && value.isFinite ? value.toInt() : otherwise;

/// A sample rate a player can work with, or [usual] when it can't be right.
int asSampleRate(Object? value, int usual) {
  final rate = asInt(value, usual);
  return rate >= 4000 && rate <= 192000 ? rate : usual;
}
