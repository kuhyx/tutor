/// Pages of Wikipedia and Wikibooks as sources for cards, from the MediaWiki
/// API.
///
/// The text that a page gives here is kept in [Sources]: the model writes from
/// the same text that the check of an excerpt reads. Each answer of the API is
/// kept on disk.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/url_quote.dart';
import 'package:tutor_server/src/web_address.dart';
import 'package:tutor_server/src/web_get.dart';

/// The host of Wikipedia.
const wikipedia = 'en.wikipedia.org';

/// The host of Wikibooks.
const wikibooks = 'en.wikibooks.org';

/// A shorter page is no source.
const minSourceChars = 1500;

/// What the model sees of a page.
const maxSourceWords = 2500;

/// The most pages to choose from.
const maxCandidates = 8;

const _agent = 'tutor-curriculum/0.1 (https://github.com/kuhyx/tutor)';

/// How many hits of a search to look at on each site.
const List<(String, int)> _tries = [(wikipedia, 4), (wikibooks, 3)];
const _listStarts = [
  'list of', 'lists of', 'index of', 'outline of', 'timeline of', //
  'glossary of', 'bibliography of',
];

/// A page as the model sees it.
typedef Source = ({String url, String title, String text});

/// A page that may be a source, with its whole text.
class WikiPage {
  /// The page [title] of [host]; [isExact] when its title was asked for.
  const new(this.host, this.title, this.text, {required this.isExact});

  /// The site.
  final String host;

  /// Its title.
  final String title;

  /// Its plain text.
  final String text;

  /// Whether it is the page of a title, and not the hit of a search.
  final bool isExact;

  /// The address that a card names.
  String get url => wikiUrl(host, title);
}

/// The address of the page [title] of [host].
String wikiUrl(String host, String title) =>
    'https://$host/wiki/${urlQuote(title.replaceAll(' ', '_'))}';

/// The site and the title of an address; null for one of no wiki.
(String host, String title)? wikiArticle(String url) {
  const start = '/wiki/';
  final address = WebAddress.of(url);
  final host = address.host;
  if (host != wikipedia && host != wikibooks) return null;
  if (!address.path.startsWith(start)) return null;
  final name = urlUnquote(address.path.substring(start.length));
  return (host!, name.replaceAll('_', ' '));
}

/// [text] cut to [maxSourceWords].
String clipSource(String text) =>
    splitWords(text).take(maxSourceWords).join(' ');

/// Lists, outlines and pages with many meanings are no source.
bool _isList(String title) {
  final lower = pythonLower(title);
  return _listStarts.any(lower.startsWith) ||
      lower.contains('(disambiguation)');
}

/// The body of [url], an address of one of the two APIs.
Future<List<int>> wikiGet(String url) async {
  if (!url.startsWith('https://$wikipedia/') &&
      !url.startsWith('https://$wikibooks/')) {
    throw ArgumentError('not a MediaWiki API URL: $url');
  }
  return await webGet(url, agent: _agent);
}

/// The two sites.
class Wiki {
  /// Keeps the answers in [cache] and the texts of pages in [sources].
  const new(this.cache, this.sources, {this.fetch = wikiGet});

  /// That of the user; `TUTOR_WIKI_CACHE` moves it.
  factory ofUser(Sources sources) {
    final said = Platform.environment['TUTOR_WIKI_CACHE'] ?? '';
    final home = Platform.environment['HOME'];
    return Wiki(
      Directory(said.isEmpty ? '$home/.cache/tutor/wiki' : said),
      sources,
    );
  }

  /// The answers, each named by its address.
  final Directory cache;

  /// The texts of the pages.
  final Sources sources;

  /// Asks the API.
  final Fetch fetch;

  Future<Json> _ask(String host, Map<String, Object> what) async {
    final query = urlQuery({
      'action': 'query',
      ...what,
      'format': 'json',
      'formatversion': '2',
    });
    final url = 'https://$host/w/api.php?$query';
    final name = sha256.convert(utf8.encode(url)).toString().substring(0, 24);
    final file = File('${cache.path}/$name');
    final List<int> body;
    if (file.existsSync()) {
      body = file.readAsBytesSync();
    } else {
      body = await fetch(url);
      file
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(body);
    }
    return switch (pythonJsonDecodeBytes(body)) {
      {'query': final Json found} => found,
      _ => {},
    };
  }

  Future<Json> _firstPage(String host, Map<String, Object> what) async =>
      switch (await _ask(host, what)) {
        {'pages': [final Json page, ...]} => page,
        _ => {},
      };

  /// The titles of the first [limit] hits for [query].
  Future<List<String>> search(String host, String query, int limit) async {
    final found = await _ask(host, {
      'list': 'search',
      'srsearch': query,
      'srlimit': limit,
    });
    return [
      if (found['search'] case final List<Object?> hits)
        for (final hit in hits)
          if (hit is Json && hit.containsKey('title'))
            pythonStrOf(hit['title']),
    ];
  }

  /// Keeps the text of the wiki page [url] again when the cache lost it. Else
  /// a later check would read the HTML page, not the text that the model saw.
  Future<void> reseed(String url) async {
    final found = wikiArticle(url);
    if (found == null || sources.isCached(url)) return;
    final page = await _firstPage(found.$1, {
      'prop': 'extracts',
      'explaintext': 1,
      'titles': found.$2,
    });
    if (page['extract'] case final String text when text.isNotEmpty) {
      sources.seedText(url, text);
    }
  }

  /// [reseed]; a failure only goes to the log, as the page itself is there.
  Future<void> tryReseed(String url) async {
    try {
      await reseed(url);
    } on FetchError catch (error) {
      sources.warn('could not re-seed $url: $error');
    } on IOException catch (error) {
      sources.warn('could not re-seed $url: $error');
    } on FormatException catch (error) {
      sources.warn('could not re-seed $url: $error');
    }
  }

  /// Why the excerpt of [card] is not in its source; null when it is.
  Future<String?> sourceProblem(String id, CardRecord card) async {
    await tryReseed(card.source);
    return await sources.checkExcerpt(id, card.source, card.excerpt);
  }

  /// The page that [title] leads to; null when there is none, or it is no
  /// source.
  Future<WikiPage?> page(
    String host,
    String title, {
    required bool isExact,
  }) async {
    final page = await _firstPage(host, {
      'prop': 'extracts|pageprops',
      'ppprop': 'disambiguation',
      'explaintext': 1,
      'redirects': 1,
      'titles': title,
    });
    if (page case {'pageprops': {'disambiguation': _}}) return null;
    return switch (page) {
      {'extract': final String text, 'title': final String name}
          when lengthOf(text) >= minSourceChars && !_isList(name) =>
        WikiPage(host, name, text, isExact: isExact),
      _ => null,
    };
  }

  /// At most [maxCandidates] pages: those of [titles] on Wikipedia, then the
  /// hits for each of [queries] on both sites.
  Future<List<WikiPage>> candidates(
    List<String> titles,
    List<String> queries,
  ) async {
    final wanted = [
      for (final title in titles) (wikipedia, title, true),
      for (final query in queries)
        for (final (host, limit) in _tries)
          for (final title in await search(host, query, limit))
            (host, title, false),
    ];
    final found = <String, WikiPage>{};
    for (final (host, title, isExact) in wanted) {
      if (found.length >= maxCandidates) break;
      if (_isList(title)) continue;
      final hit = await page(host, title, isExact: isExact);
      if (hit != null) found.putIfAbsent(hit.url, () => hit);
    }
    return [...found.values];
  }

  /// Keeps the text of [chosen]; gives what the model sees.
  Source seed(WikiPage chosen) => (
    url: chosen.url,
    title: chosen.title,
    text: clipSource(sources.seedText(chosen.url, chosen.text)),
  );
}
