/// What to shorten on a card that is too tall for a phone.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';

String _tooLong(int number, String line) =>
    'code line $number has ${line.runes.length} characters, at most '
    '$kCodeMaxChars: ${pythonReprOf(pythonStrip(line))}';

/// What a writer of cards must know of the page of a phone.
const fitRule =
    'The whole card (front, back, code, mnemonic, excerpt and source) must '
    'fit ONE phone page: keep the front, back and excerpt brief. A card that '
    'does not is refused as `too tall for a phone: <field>`, naming the '
    'field that takes the most room; shorten that field (or split the idea '
    r'into two cards). Sizes that fit, in characters as shown (in $...$ '
    'math each command counts one character, braces and ^ _ none): front 70, '
    'back 120, code 6 lines, mnemonic 36, excerpt 70. With no code the back '
    'may run to 220; beside 10 lines of code it gets only 30.';

/// The lines and the fields of [card] that are too much; empty when it fits.
String fitHint(Json card) {
  String text(String name) => switch (card[name]) {
    final String text => text,
    _ => '',
  };
  final measured = measureCard(
    front: text('front'),
    back: text('back'),
    code: text('code'),
    mnemonic: text('mnemonic'),
    excerpt: text('excerpt'),
    source: text('source'),
  );
  if (measured.fits) return '';
  final lines = codeLines(text('code'));
  final shares = [
    for (final MapEntry(key: name, value: height) in measured.heights.entries)
      '$name $height',
  ].join(', ');
  return [
    if (lines.length > kCodeMaxLines)
      'code has ${lines.length} lines, at most $kCodeMaxLines',
    for (final (at, line) in lines.indexed)
      if (line.runes.length > kCodeMaxChars) _tooLong(at + 1, line),
    if (measured.height > kPageBudget)
      'the card is ${measured.height} dp tall, at most $kPageBudget ($shares)',
  ].join('; ');
}
