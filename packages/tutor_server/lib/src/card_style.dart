/// The standing rule of a subject for its cards, from `profile.json`.
///
/// Each call that writes or checks a card reads it after its own rules.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// What stands before the style in a prompt.
const styleHead =
    'Card style the learner asked for on this subject (it wins over the '
    'rules above where they clash; excerpt and budget rules still hold)';

/// What stands before the words that no card may hold.
const neverName =
    'Never name any of these, in no field of a card (the excerpt included); '
    'teach the idea behind them without a name';

/// The `card_style` and the `never_name` of [profile], empty when unset.
String cardStyle(Json? profile) {
  final style = profile?['card_style'];
  final words = bannedWords(profile);
  return [
    if (style is String) pythonStrip(style),
    if (words.isNotEmpty) '$neverName: ${words.join(', ')}.',
  ].where((line) => line.isNotEmpty).join('\n');
}

/// [profile] with the part of its `module_style` for [module] laid over it.
Json profileOfModule(Json? profile, String module) => {
  ...?profile,
  if (profile?['module_style'] case final Json styles)
    if (styles[module] case final Json over) ...over,
};

/// [text] with [style] below it; [text] alone when there is no style.
String withStyle(String text, String style) =>
    style.isEmpty ? text : '$text\n\n$styleHead:\n$style';

/// The `max_cards` of [profile], or [usual] when that is not a count.
int cardLimit(Json? profile, int usual) => switch (profile?['max_cards']) {
  final int most when most > 0 => most,
  _ => usual,
};

/// The words that no card of [profile] may hold.
List<String> bannedWords(Json? profile) => switch (profile?['never_name']) {
  final List<Object?> words => [
    for (final word in words)
      if (word is String)
        if (pythonStrip(word) case final clean when clean.isNotEmpty) clean,
  ],
  _ => const [],
};

final RegExp _joint = pythonRegExp(r'[\s-]+');

/// Those of [words] that one of [texts] holds as a whole word, in any case.
///
/// A hyphen may stand for a space, and a plural "s" counts too.
List<String> namedIn(Iterable<String> words, Iterable<String> texts) {
  final text = texts.join('\n');
  return [
    for (final word in words)
      if (_pattern(word).hasMatch(text)) word,
  ];
}

RegExp _pattern(String word) {
  final parts = [
    for (final part in word.split(_joint))
      if (part.isNotEmpty) RegExp.escape(part),
  ].join('[$pythonSpaceClass-]+');
  const letter = '[$pythonWordClass]';
  return RegExp(
    '(?<!$letter)${parts}s?(?!$letter)',
    caseSensitive: false,
    unicode: true,
  );
}
