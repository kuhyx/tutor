/// The model on this computer (Ollama), for what Claude cannot answer while its
/// limit is spent.
///
/// One call without streaming. The schema goes along as `format`, so the answer
/// has the form that Claude would give it. Null means "not here either".
library;

import 'package:tutor_server/src/json_call.dart';
import 'package:tutor_server/src/phone_model.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _home = 'http://localhost:11434';
const _probe = Duration(seconds: 2);

/// The model.
const localModelName = 'qwen3:30b-a3b-instruct-2507-q4_K_M';

/// The first call also loads the model.
const _patience = Duration(minutes: 3);

/// Ollama cuts a longer prompt without a word, and its own 8192 is too little
/// for the rules and the talk of a session.
const _context = 16384;

/// An outage lasts for hours: the model stays loaded between two turns.
const _keepAlive = '15m';

/// The model on this computer, or the small one of the phone.
class LocalModel {
  /// For a server with this [environment]: `TUTOR_LOCAL_MODEL_URL` moves it.
  const new({required this.environment, required this.warn});

  /// The environment of the server.
  final Map<String, String> environment;

  /// Gets each thing that goes wrong.
  final void Function(String) warn;

  PhoneModel get _phone =>
      PhoneModel(environment['PHONE_MODEL_URL'] ?? '', warn: warn);

  String _url(String path) {
    final base = environment['TUTOR_LOCAL_MODEL_URL'] ?? _home;
    return '${base.replaceFirst(RegExp(r'/+$'), '')}$path';
  }

  /// Whether the server answers and has the model. It loads nothing.
  Future<bool> isReady() async {
    final phone = _phone;
    if (phone.isHere) return await phone.isReady();
    try {
      return switch (await jsonCall(_url('/api/tags'), limit: _probe)) {
        {'models': final List<Object?> models} => models.any(
          (one) => one is Json && one['name'] == localModelName,
        ),
        _ => false,
      };
    } on Exception catch (error) {
      warn('local model unreachable: $error');
      return false;
    }
  }

  /// The next answer to [said], in the form of [schema]; null when none comes.
  Future<Json?> chat(String system, List<Said> said, Json schema) async {
    final phone = _phone;
    if (phone.isHere) return await phone.chat(system, said, schema);
    final Object? answer;
    try {
      answer = await jsonCall(
        _url('/api/chat'),
        limit: _patience,
        body: {
          'model': localModelName,
          'stream': false,
          'think': false,
          'format': schema,
          'keep_alive': _keepAlive,
          'options': {'num_ctx': _context},
          'messages': messageFields(system, said),
        },
      );
    } on Exception catch (error) {
      warn('local model did not answer: $error');
      return null;
    }
    final content = switch (answer) {
      {'message': {'content': final content}} => textOr(content),
      _ => '',
    };
    final found = objectIn(content);
    if (found == null) warn('local model gave no JSON object');
    return found;
  }

  /// The answer to one question.
  Future<Json?> ask(String system, String prompt, Json schema) =>
      chat(system, [(role: 'user', text: prompt)], schema);
}
