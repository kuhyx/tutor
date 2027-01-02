/// Which replies are filler, so that they never earn credit.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/src/casefold.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

// Replies that show no thought on their own. The last two are the Hint chip of
// the app: the tutor answers them, but they pay nothing.
const _filler = [
  '', '?', 'k', 'kk', 'ok', 'oki', 'okay', 'ok ok', 'ok thanks', 'ok got it', //
  'yes ok', 'ok yes', 'ok sure', 'sure', 'fine', 'cool', 'nice', 'great', //
  'got it', 'gotcha', 'i see', 'right', 'alright', 'mhm', 'hm', 'um', 'uh', //
  'idk', 'i dont know', 'dunno', 'no idea', 'whatever', 'idc', 'lol', 'lmao', //
  'thanks', 'thx', 'ty', 'continue', 'go on', 'next', 'more', 'and', //
  'hint', 'give me a hint',
];

// A real answer while a check is open, filler at any other time.
const _shortAnswers = ['yes', 'no', 'yep', 'yeah', 'ya', 'nope', 'y', 'n'];

final RegExp _strip = pythonRegExp(r'[^\w\s?]');
final _repeat = RegExp(r'([^\n])\1+', unicode: true);
final RegExp _space = pythonRegExp(r'\s+');

/// [text] in lower case without punctuation but `?`, and with each run of one
/// letter made one: "okkk" is "ok".
String normaliseReply(String text) {
  final composed = unorm.nfc(pythonLower(text));
  final stripped = composed.replaceAll(_strip, '').replaceAll('_', '');
  final squeezed = stripped.replaceAllMapped(_repeat, (found) => found[1]!);
  return pythonStrip(squeezed.replaceAll(_space, ' '));
}

final Set<String> _fillerSet = {..._filler.map(normaliseReply)};
final Set<String> _shortSet = {..._shortAnswers.map(normaliseReply)};

/// Whether [text] is filler; a bare yes or no answers an open check.
bool isFiller(String text, {required bool checkOpen}) {
  final reply = normaliseReply(text);
  return _shortSet.contains(reply) ? !checkOpen : _fillerSet.contains(reply);
}
