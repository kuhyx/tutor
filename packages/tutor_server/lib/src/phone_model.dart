/// The small model of claude-phone, behind an address in `PHONE_MODEL_URL`.
///
/// The address holds a secret, so the log never shows it. The first call may
/// take a minute, for the model is loaded then. A refused connection means that
/// there is no small model now.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/json_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _probe = Duration(seconds: 2);

/// So long a server that loads its model is waited for.
const _loading = Duration(seconds: 90);

/// It reads 5000 characters and writes some 300 tokens, slowly.
const _patience = Duration(minutes: 7);

const _mostTokens = 700;

/// In characters, some 1900 tokens. A card draft is longer: it would take many
/// minutes and come out badly.
const _mostPrompt = 6500;

/// One message of a conversation: its role and its text.
typedef Said = ({String role, String text});

/// [said] as the model servers want it.
List<Json> messageFields(String system, List<Said> said) => [
  {'role': 'system', 'content': system},
  for (final one in said) {'role': one.role, 'content': one.text},
];

/// The small model on the phone.
class PhoneModel {
  /// At [address]; empty when claude-phone gave none.
  new(String address, {required this.warn})
    : address = address.replaceFirst(RegExp(r'/+$'), '');

  /// Without a slash at its end.
  final String address;

  /// Gets each thing that goes wrong.
  final void Function(String) warn;

  /// Whether claude-phone gave an address.
  bool get isHere => address.isNotEmpty;

  /// The status of `/health`; null when nothing answers.
  Future<int?> _health() async {
    if (!isHere) return null;
    try {
      return await httpStatus('$address/health', limit: _probe);
    } on Exception catch (error) {
      warn('the small model does not answer: ${error.runtimeType}');
      return null;
    }
  }

  /// Whether a server answers; one that still loads gets [wait] more.
  ///
  /// claude-phone does not promise `/health`: any other status also says that
  /// the server is there.
  Future<bool> isReady([Duration wait = Duration.zero]) async {
    final waited = Stopwatch()..start();
    var status = await _health();
    while (status == HttpStatus.serviceUnavailable && waited.elapsed < wait) {
      await Future<void>.delayed(const Duration(seconds: 1));
      status = await _health();
    }
    return status != null &&
        (status != HttpStatus.serviceUnavailable || wait == Duration.zero);
  }

  /// The next answer to [said], in the form of [schema]; null when none comes.
  Future<Json?> chat(String system, List<Said> said, Json schema) async {
    var size = lengthOf(system);
    for (final one in said) {
      size += lengthOf(one.text);
    }
    if (size > _mostPrompt) {
      warn('$size characters are too many for the small model');
      return null;
    }
    if (!await isReady(_loading)) return null;
    final Object? answer;
    try {
      answer = await jsonCall(
        '$address/v1/chat/completions',
        limit: _patience,
        body: {
          'model': 'local',
          'messages': messageFields(system, said),
          'response_format': {
            'type': 'json_schema',
            'json_schema': {'name': 'answer', 'strict': true, 'schema': schema},
          },
          'max_tokens': _mostTokens,
          'temperature': 0.3,
          'chat_template_kwargs': {'enable_thinking': false},
        },
      );
    } on HttpRefusal catch (error) {
      warn('the small model failed: $error');
      return null;
    } on Exception catch (error) {
      // Its text may show the address.
      warn('the small model failed: ${error.runtimeType}');
      return null;
    }
    final text = switch (answer) {
      {'choices': [{'message': {'content': final String text}}, ...]} => text,
      _ => '',
    };
    final found = objectIn(text);
    if (found == null) warn('the small model gave no JSON object');
    return found;
  }
}

/// The JSON object that [text] is; null if it is anything else.
Json? objectIn(String text) {
  try {
    final found = jsonDecode(text);
    return found is Json ? found : null;
  } on FormatException {
    return null;
  }
}
