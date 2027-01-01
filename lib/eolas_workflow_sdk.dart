/// Run [Eolas Cloud](https://eolas.cloud) workflows from Flutter and Dart.
///
/// ```dart
/// final client = EolasWorkflowClient(url: url, getAccessToken: tokenFromYourServer);
/// final run = await client.run({'question': 'What is new?'});
/// await for (final event in run.events) {
///   if (event is TextChunk) print(event.delta);
/// }
/// final result = await run.done;
/// ```
library;

export 'src/audio.dart' show decodeMulaw16k, encodeMulaw16k;
export 'src/client.dart' show EolasWorkflowClient, WorkflowRun;
export 'src/events.dart';
export 'src/exceptions.dart';
export 'src/models.dart'
    show
        InputField,
        NodeState,
        NodeStatus,
        RunResult,
        RunStatus,
        TranscriptTurn,
        WorkflowInfo;
export 'src/token.dart' show createAccessToken;
export 'src/voice.dart' show VoiceSession;
export 'src/webhook.dart' show WebhookReceipt, signWebhookBody, triggerWebhook;
