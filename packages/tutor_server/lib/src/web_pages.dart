/// Subjects whose goal names web pages: their cards come from those pages only.
///
/// The model writes from the same kept text that the check of an excerpt reads.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/web_address.dart';
import 'package:tutor_server/src/wiki.dart';

const _maxPinned = 20;
// An essay runs long: the usual clip would hide most of it.
const _maxWords = 8000;
const _maxTitle = 80;

final RegExp _address = pythonRegExp(r'''https://[^\s<>"'()\[\]{}]+''');
final RegExp _trailing = RegExp(r'[.,;:!?]+$');

/// The file of a merged subject with the pages of each module.
const pinsFile = 'pinned.json';

/// The `https` addresses in [goal], each once, at most 20.
List<String> pinnedIn(String goal) => [
  ...{
    for (final found in _address.allMatches(goal))
      found[0]!.replaceFirst(_trailing, ''),
  }.take(_maxPinned),
];

/// The pages that the file in [folder] has for [module]; none: those of the
/// goal count.
List<String> modulePins(Directory folder, String module) {
  final pinned = readJson(File('${folder.path}/$pinsFile'));
  final pages = pinned is Json ? pinned[module] : null;
  return pages is List<Object?>
      ? pinnedIn(pages.whereType<String>().join(' '))
      : const [];
}

/// [goal] without its addresses.
String withoutAddresses(String goal) => goal.replaceAll(_address, ' ');

/// The first line of [text], else the last part of [url].
String pageTitle(String text, String url) {
  final first = splitWords(pythonStrip(text).split('\n').first).join(' ');
  if (first.isNotEmpty) return firstChars(first, _maxTitle);
  final address = WebAddress.of(url);
  final name = address.path.replaceFirst(RegExp(r'/+$'), '').split('/').last;
  return name.isEmpty ? address.place : name;
}

/// The pages [urls] that have text, whole.
///
/// A page that cannot be read is left out; a [RequestError] if none is left.
Future<List<Source>> fetchPages(Sources sources, List<String> urls) async {
  final pages = <Source>[];
  final skipped = <String>[];
  void skip(String why) {
    skipped.add(why);
    sources.warn('pinned page skipped: $why');
  }

  for (final url in urls) {
    final String text;
    try {
      text = await sources.pageText(url);
    } on FetchError catch (error) {
      skip('cannot fetch $url: $error');
      continue;
    } on IOException catch (error) {
      skip('cannot fetch $url: $error');
      continue;
    }
    final size = lengthOf(text);
    if (size < minSourceChars) {
      skip('$url has too little text to teach from ($size chars)');
      continue;
    }
    pages.add((url: url, title: pageTitle(text, url), text: text));
  }
  if (pages.isEmpty && skipped.isNotEmpty) {
    throw RequestError(
      RequestCode.badRequest,
      skipped.join('; '),
      errorKind: ErrorKind.sourcesMissing.wire,
    );
  }
  return pages;
}

/// What the model sees of [page]; the check reads it all.
Source clippedPage(Source page) => (
  url: page.url,
  title: page.title,
  text: splitWords(page.text).take(_maxWords).join(' '),
);

/// The pages as the planner sees them: the first [lead] words of each.
String pageListing(List<Source> pages, {int lead = 120}) {
  String shownOf(Source page) =>
      '<page title="${page.title}" url="${page.url}">\n'
      '${splitWords(page.text).take(lead).join(' ')}\n</page>';

  final shown = pages.map(shownOf).join('\n\n');
  return 'This subject is PINNED: every card is written ONLY from the pages '
      'below, not from Wikipedia or Wikibooks. Plan modules these pages '
      'cover well, each drawing on one or more of them; a module `title` '
      'names the idea plainly.\n\n$shown';
}
