/// A small chat with an Eolas Cloud workflow.
///
/// The workflow needs an input called `message`. Your server gives the app its access
/// tokens, as plain text (see "In an app" in the README):
///
///     flutter create .
///     flutter run --dart-define=EOLAS_URL=wss://api.eolas.cloud/api/wf-external/… \
///                 --dart-define=TOKEN_URL=https://example.com/eolas-token
library;

import 'package:eolas_workflow_sdk/eolas_workflow_sdk.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() => runApp(MaterialApp(
      title: 'Eolas Cloud chat',
      theme: ThemeData(colorSchemeSeed: const Color(0xff297975)),
      home: ChatPage(
        client: EolasWorkflowClient(
          url: const String.fromEnvironment('EOLAS_URL'),
          getAccessToken: () async {
            final answer = await http
                .get(Uri.parse(const String.fromEnvironment('TOKEN_URL')));
            if (answer.statusCode != 200) {
              throw const EolasException('Your server gave no access token.');
            }
            return answer.body.trim();
          },
        ),
      ),
    ));

/// A conversation.
class ChatPage extends StatefulWidget {
  /// Creates the page.
  const ChatPage({super.key, required this.client});

  /// The connection to the workflow.
  final EolasWorkflowClient client;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _field = TextEditingController();
  final _messages = <({bool mine, String text})>[];
  bool _busy = false;

  @override
  void dispose() {
    widget.client.close();
    _field.dispose();
    super.dispose();
  }

  void _show(String text, {bool mine = false, bool replace = false}) {
    if (!mounted) return;
    setState(() {
      if (replace) _messages.removeLast();
      _messages.add((mine: mine, text: text));
    });
  }

  Future<void> _send() async {
    final message = _field.text.trim();
    if (message.isEmpty || _busy) return;
    _field.clear();
    setState(() => _busy = true);
    _show(message, mine: true);
    _show('…');
    try {
      final run = await widget.client.run({'message': message});
      var answer = '';
      await for (final event in run.events) {
        switch (event) {
          case TextChunk(:final delta):
            _show(answer += delta, replace: true);
          case InputRequested(
              :final nodeKey,
              :final message,
              :final fields,
              wantsFiles: false
            ):
            run.resume(nodeKey, await _ask(message, fields));
          default:
        }
      }
      final result = await run.done;
      _show(result.ok ? result.finalOutput : 'Sorry, that went wrong.',
          replace: true);
    } on EolasException catch (error) {
      debugPrint(
          '$error'); // Written for you, not for the people who use your app.
      _show('Sorry, I can’t answer right now.', replace: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// The form of a Human Input step.
  Future<Map<String, String>> _ask(
      String message, List<Map<String, dynamic>> fields) async {
    final answers = {for (final field in fields) '${field['key']}': ''};
    if (!mounted) return answers;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(message),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final field in fields)
            TextField(
              decoration: InputDecoration(
                  labelText: '${field['label'] ?? field['key']}'),
              onChanged: (text) => answers['${field['key']}'] = text,
            ),
        ]),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Answer'))
        ],
      ),
    );
    return answers;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Eolas Cloud chat')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
                reverse: true,
                padding: const EdgeInsets.all(16),
                children: [
                  for (final (:mine, :text) in _messages.reversed)
                    Align(
                      alignment:
                          mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        constraints: const BoxConstraints(maxWidth: 480),
                        decoration: BoxDecoration(
                          color: mine
                              ? colors.primaryContainer
                              : colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: SelectableText(text),
                      ),
                    ),
                ]),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _field,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                      hintText: 'Write a message',
                      border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                  onPressed: _busy ? null : _send,
                  tooltip: 'Send',
                  icon: const Icon(Icons.send)),
            ]),
          ),
        ]),
      ),
    );
  }
}
