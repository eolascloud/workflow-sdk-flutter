# Eolas Cloud Workflow SDK for Flutter and Dart

Run [Eolas Cloud](https://eolas.cloud) workflows from your Flutter app: on phones, on computers and on the web. It's plain Dart, so it also works in Dart servers and command-line programs.

- Start runs and get their results
- Follow each step, and show an agent's text as it's written
- Answer Human Input steps, and send files and voice messages
- Hold live voice calls
- Trigger webhooks, signed or not

**Contents:** [Install](#install) · [Quick start](#quick-start) · [In an app](#in-an-app) · [Follow a run](#follow-a-run) · [Answer a step](#answer-a-step) · [Voice calls](#voice-calls) · [Webhooks](#webhooks) · [Errors](#errors) · [Good to know](#good-to-know) · [Example](#example)

## Install

```bash
flutter pub add eolas_workflow_sdk
```

You need Dart 3.6 or newer, which comes with Flutter 3.27.

Two platforms ask for permission to use the network:

- **Android:** add `<uses-permission android:name="android.permission.INTERNET"/>` to `android/app/src/main/AndroidManifest.xml`
- **macOS:** add `com.apple.security.network.client` with the value `true` to both `.entitlements` files in `macos/Runner`

## Quick start

In the Eolas Cloud app, add a **Workflow SDK** node to your workflow. It needs no edges. Open it and press **Generate Keys**. You get:

- a **URL**: `wss://api.eolas.cloud/api/wf-external/<public token>`
- a **secret**, shown once. It can start runs on your account

No Eolas Cloud account yet? [Create your first workflow](https://eolas.cloud/docs/getting-started).

To try it on your own computer, connect with the secret:

```dart
import 'package:eolas_workflow_sdk/eolas_workflow_sdk.dart';

Future<void> main() async {
  final client = EolasWorkflowClient(
    url: 'wss://api.eolas.cloud/api/wf-external/…',
    secret: '…', // Never in an app: see the next section.
  );
  final result = await client.runAndWait({'city': 'Dublin'});
  print(result.ok ? result.finalOutput : 'It failed: ${result.error}');
  client.close();
}
```

`{'city': 'Dublin'}` becomes `{{input.city}}` in the workflow. `runAndWait` waits up to 5 minutes, then cancels the run and throws a `TimeoutException`. Pass another `Duration` as the second argument.

`result.outputs['reply']` is the output of the step with the key `reply`. Prefer it to `finalOutput` in real code: it stays right when somebody adds a step at the end.

## In an app

**Never put the secret in an app.** Anybody who downloads the app can read it, and start runs with your credits. Your server keeps the secret, and gives the app an access token for each connection:

```dart
final client = EolasWorkflowClient(
  url: 'wss://api.eolas.cloud/api/wf-external/…',
  getAccessToken: () async {
    final answer = await http.get(Uri.parse('https://example.com/eolas-token'), headers: signedInHeaders);
    if (answer.statusCode != 200) throw const EolasException('No access token');
    return answer.body;
  },
);
```

On your server, check who is asking, then sign the token. For instance with Node.js:

```js
import { createAccessToken } from '@eolas.cloud/workflow-sdk';

app.get('/eolas-token', requireLogin, async (req, res) => {
  res.send(await createAccessToken(PUBLIC_TOKEN, process.env.EOLAS_WORKFLOW_SECRET, { scope: 'own' }));
});
```

The [PHP](https://github.com/eolascloud/workflow-sdk-php) and [Rust](https://github.com/eolascloud/workflow-sdk-rust) SDKs can sign them too, and so can a Dart server: `createAccessToken(publicToken, secret)`.

With such a token, people see and control only the runs they start. They do choose the inputs, and can see every step's output.

### People who aren't signed in

Let your server choose the inputs, and give the app access to that one run. Make it with `visitorAccess()` of the [JavaScript](https://github.com/eolascloud/workflow-sdk-js) or PHP SDK, or `visitor_access()` of the Rust SDK. Nobody can read or change the inputs, or start another run:

```dart
final answer = await http.post(Uri.parse('https://example.com/start-chat'));
final access = jsonDecode(answer.body) as Map<String, dynamic>;

final client = EolasWorkflowClient(url: access['url'] as String, accessToken: access['token'] as String);
final run = await client.run(access['inputs'] as Map<String, dynamic>);
```

Every run uses your credits, so limit how often one person can ask your server for this.

## Follow a run

```dart
final run = await client.run({'topic': 'solar panels'});

await for (final event in run.events) {
  switch (event) {
    case TextChunk(:final delta):
      setState(() => answer += delta);
    case NodeChanged(:final node):
      debugPrint('${node.key}: ${node.status.name}');
    default:
  }
}
final result = await run.done;
```

Events are kept until you listen, so you never miss the first ones. The stream has one listener; use `run.events.asBroadcastStream()` for more. Call `run.cancel()` to stop the run.

| Event | What it has |
|---|---|
| `NodeChanged` | `node`: a step's `key`, `status`, and `output` or `error` once there is one. `output` holds the first 300 characters; the result has all of it |
| `TextChunk` | `nodeKey`, `delta`: the next piece of an agent's text |
| `InputRequested` | `nodeKey`, `message`, `fields`, `wantsFiles`, `requiredFiles`: [answer it](#answer-a-step) |
| `RecordingRequested` | `nodeKey`: [send a recording](#answer-a-step) |
| `RecordingTranscribed` | `nodeKey`, `text`: what was said in it |
| `SpeechStarted` | `nodeKey`, `text`, `autoPlay`, `requireConfirmation`: a Text to Speech step speaks |
| `SpeechAudio` | `nodeKey`, `data`, `sampleRate`, `format`, `sequence`: a piece of that speech. The format `raw` is 16-bit mono PCM |
| `FileShown` | `nodeKey`, `filename`, `mimeType`, `data`: a file from a File Preview step |
| `VoiceStarted` and others | See [Voice calls](#voice-calls) |
| `RunPaused`, `RunResumed` | Somebody paused the run in the Eolas Cloud app |
| `RequestRefused` | `message`: Eolas Cloud refused something you sent. The run goes on |
| `RunFinished` | `result`: the same as `await run.done`. Always the last one |
| `OtherEvent` | `type`, `raw`: a message this version doesn't know |

## Answer a step

Some steps wait for a person. Answer them while you follow the run:

```dart
switch (event) {
  case InputRequested(wantsFiles: true, :final nodeKey):
    run.sendFiles(nodeKey, {'invoice.pdf': pdfBytes});
  case InputRequested(:final nodeKey):
    run.resume(nodeKey, {'decision': 'yes'}); // The keys come from event.fields.
  case RecordingRequested(:final nodeKey):
    run.sendRecording(nodeKey, wavBytes, mimeType: 'audio/wav');
  case SpeechStarted(requireConfirmation: true, :final nodeKey):
    run.resume(nodeKey); // When you have played it. The run waits two minutes at most.
  default:
}
```

Recordings can be WebM, Ogg, WAV, MP3, MP4 or FLAC files.

## Voice calls

When a run reaches a **Realtime Speech** step, you get a `VoiceSession`. Sound is mono, 16-bit PCM at 24 kHz in both directions. This records with the [record](https://pub.dev/packages/record) package; `speaker` stands for the PCM player you use:

```dart
final recorder = AudioRecorder();
await for (final event in run.events) {
  switch (event) {
    case VoiceStarted(:final session):
      await session.start();
      final microphone = await recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits, sampleRate: 24000, numChannels: 1, echoCancel: true));
      microphone.listen(session.sendAudio);
    case VoiceAudio(:final data):
      speaker.play(data);
    case VoiceUserSpeaking():
      speaker.stop(); // They interrupt the assistant.
    case VoiceTranscript(:final turn):
      debugPrint('${turn.fromUser ? 'You' : 'Assistant'}: ${turn.text}');
    case VoiceEnded():
      await recorder.stop();
    default:
  }
}
```

| Method | What it does |
|---|---|
| `start()` | Begins the call. With `compact: true` it uses a third of the data, for slow connections |
| `sendAudio(pcm)` | Sends sound from the microphone |
| `sendText(text)` | Says something in writing |
| `interrupt(played: …)` | Stops the assistant's answer |
| `commit()`, `clear()` | Ends the person's turn, or forgets what they said, if your step doesn't detect turns itself |
| `end()` | Hangs up. The run goes on with the transcript |

There are also `VoiceReplyStarted`, `VoiceReplyEnded`, `VoiceToolUsed` and `VoiceTimedOut`. The app needs permission to use the microphone: follow the steps of your recording package.

## Webhooks

A webhook starts a run with one HTTP request and doesn't wait for the result. Its URL is a password, so **use this on a server**, not in an app:

```dart
final receipt = await triggerWebhook(webhookUrl, {'orderId': 1042}, signingSecret: signingSecret);
print(receipt.runId);
```

Leave out `signingSecret` unless **signed requests** is on (Eolas Cloud format). See [Webhooks](https://eolas.cloud/docs/webhooks).

## Errors

```dart
try {
  final result = await client.runAndWait({'city': 'Dublin'}, const Duration(minutes: 1));
  if (!result.ok) print('The run ${result.status.name}: ${result.error}');
} on TimeoutException {
  // It took over a minute, and was cancelled.
} on EolasConnectionLost {
  // The network went away. The run goes on in Eolas Cloud.
} on EolasException catch (error) {
  // Eolas Cloud couldn't be reached, or refused. error.httpStatus may say why.
}
```

- A run that **fails inside the workflow** is not an exception. Check `result.ok`.
- These messages are written for you, not for the people who use your app.
- Mistakes in what you pass, such as a wrong URL, throw Dart's `ArgumentError`.

| `httpStatus` | Meaning |
|---|---|
| 401 | The secret is wrong, or the access token expired. Also check your server's clock |
| 402 | Webhook: your credits are used up |
| 403 | The token was already used, or the Workflow SDK node doesn't allow this address |
| 404 | Eolas Cloud doesn't know this URL. Generate the keys, or the webhook URL, again |
| 429 | Too many requests: wait a little and try again |

Browsers don't say why a connection was refused, so on the web `httpStatus` is `null` for connections.

## Good to know

- **One client is enough.** Keep it while your screen or app needs it: several runs can share its connection. Call `close()` when you're done.
- **Lost connections.** Phones lose them often. `run.events` then ends and `run.done` throws `EolasConnectionLost`. The next `client.run()` connects again by itself. A run can't be followed again from a new connection, so have the workflow save its result if you can't afford to lose it.
- **Flutter web:** if the Workflow SDK node has a list of allowed origins, add your site's.
- **Tokens** work once, for one hour at most.
- **Treat outputs as untrusted.** An agent's text can contain whatever somebody asked it to write: escape it before you put it in a web page. The same goes for the name of a file the workflow shows, so don't use it as a path.
- **Limits:** about 60 new connections a minute from one IP address, and 4 MB for one message to Eolas Cloud, which is a recording or a set of files of about 3 MB. How many runs work at the same time depends on [your plan](https://eolas.cloud/docs/plans).

## Example

[example](example) is a small chat app that shows the answer as it's written, and asks what the workflow asks. Its first lines say how to run it.

## Help

- [Live connections](https://eolas.cloud/docs/live-connections): the full guide, with the protocol
- [Inputs and forms](https://eolas.cloud/docs/inputs), [variables](https://eolas.cloud/docs/variables), [webhooks](https://eolas.cloud/docs/webhooks), [security](https://eolas.cloud/docs/security)
- [Support](https://eolas.cloud/support)

To work on the SDK itself: `dart test`.

## License

[MIT](LICENSE)
