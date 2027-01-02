/// Which pages found can serve a module, by words alone.
///
/// It runs before the model chooses: a hit of the search whose title is mostly
/// words that the module never uses does not even reach the model.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/wiki.dart';

/// So much of the title of a hit must be words of the module.
const _minTitleFit = 0.6;

// The ranking reads about as much as the model is shown.
const _rankWords = 2500;
const _stem = 6;
const _plural = 4; // "gas" stays "gas", "cars" becomes "car"

final Set<String> _filler = {
  ...splitWords(
    'a about also an and are as at basic be between by can do does each for '
    'from has have how i idea in into is it its learn like main many more '
    'most of on or other our plus some such than that the their them then '
    'these they this those to together understand use used very want what '
    'when where which why with work works',
  ),
};

/// The words of [text] that say something, without a plural "s" and cut to six
/// letters.
Set<String> termsOf(String text) => {
  for (final word in tokenize(text))
    if (!_filler.contains(word)) _stemOf(word),
};

String _stemOf(String word) {
  final one = word.length >= _plural && word.endsWith('s')
      ? word.substring(0, word.length - 1)
      : word;
  return one.length > _stem ? one.substring(0, _stem) : one;
}

/// What [module] of the subject [meta] is about.
Set<String> focusOf(Meta meta, Module module) =>
    termsOf('${module.title} ${module.summary} ${meta.title} ${meta.goal}');

double _share(Set<String> words, Set<String> of) =>
    words.isEmpty ? 0 : words.intersection(of).length / words.length;

/// The share of the words of [title] that are in [wanted].
double titleFit(String title, Set<String> wanted) =>
    _share(termsOf(title), wanted);

/// The share of [wanted] that the start of [text] has.
double coverageOf(String text, Set<String> wanted) =>
    _share(wanted, termsOf(splitWords(text).take(_rankWords).join(' ')));

/// The pages asked for by title, then the hits that fit, the best first.
List<WikiPage> shortlist(List<WikiPage> pages, Set<String> wanted) {
  final hits =
      [
        for (final (at, page) in pages.indexed)
          if (!page.isExact && titleFit(page.title, wanted) >= _minTitleFit)
            (coverageOf(page.text, wanted), at, page),
      ]..sort(
        (a, b) => switch (b.$1.compareTo(a.$1)) {
          0 => a.$2.compareTo(b.$2),
          final order => order,
        },
      );
  return [
    for (final page in pages)
      if (page.isExact) page,
    for (final (_, _, page) in hits) page,
  ];
}

/// What to search for: the title of [module] and the first [extra] new words of
/// its summary.
String searchOf(Module module, {int extra = 3}) {
  final have = termsOf(module.title);
  final added = <String>[];
  for (final word in tokenize(module.summary)) {
    final key = termsOf(word);
    if (key.isEmpty || key.any(have.contains)) continue;
    if (added.length >= extra) break;
    added.add(word);
    have.addAll(key);
  }
  return [module.title, ...added].join(' ');
}
