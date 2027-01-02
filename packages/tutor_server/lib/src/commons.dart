/// The search for pictures on Wikimedia Commons, and the guarded GET.
///
/// Only https on a host of Commons is ever asked. The caches and the credit
/// of a picture are in `images.dart`.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart' show unescapeHtml;
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/url_quote.dart';
import 'package:tutor_server/src/web_address.dart';
import 'package:tutor_server/src/web_get.dart';

/// The address of the API.
const commonsApi = 'https://commons.wikimedia.org/w/api.php';

/// The wait before each new try of a search that Commons was too busy for.
const commonsWaits = [
  Duration(milliseconds: 500),
  Duration(seconds: 1),
  Duration(seconds: 2),
];

const _agent = 'tutor/0.1 (https://github.com/kuhyx/tutor; local study tool)';
const _types = ['image/jpeg', 'image/png', 'image/svg+xml', 'image/webp'];

/// The API and the two that give small pictures: an address inside an answer
/// is not trusted.
const _hosts = {
  'commons.wikimedia.org', 'upload.wikimedia.org', 'thumb.wikimedia.org', //
};

/// Words that do not say which picture is meant. Every other word counts,
/// however short: "I/O", "mA" and "4-20" are the point of some searches.
const _stop = {'a', 'an', 'and', 'of', 'the', 'in', 'on', 'for', 'to', 'with'};

final _tag = RegExp('<[^>]+>');
final RegExp _slashed = pythonRegExp(r'\b([a-z])/([a-z])\b', ignoreCase: true);

/// Commons did not answer the search, so nothing is known about the words.
class CommonsRefusal implements IOException {
  /// Commons gave [code].
  const new(this.code);

  /// Its reason.
  final String code;

  @override
  String toString() => 'Commons search refused: $code';
}

/// A file of Commons: its name, and what the API says of its picture.
typedef CommonsFile = ({String title, Json info});

/// The body of [url]; throws for anything but https on a host of Commons.
Future<List<int>> commonsGet(String url) async {
  final address = WebAddress.of(url);
  if (address.scheme != 'https' || !_hosts.contains(address.host)) {
    throw ArgumentError('not an https Commons URL: $url');
  }
  final query = address.query.isEmpty ? '' : '?${address.query}';
  return await webGet(
    'https://${address.place}${address.path}$query',
    agent: _agent,
  );
}

/// The field [key] of what Commons says of a file, as plain text.
String commonsField(Json info, String key) {
  final said = switch (info) {
    {'extmetadata': final Json all} => switch (all[key]) {
      {'value': final value} => pythonStrOf(value),
      _ => '',
    },
    _ => '',
  };
  return pythonStrip(unescapeHtml(said.replaceAll(_tag, '')));
}

/// "I/O" as "IO": the titles and the search of Commons cut it at the slash.
String _squash(String text) =>
    text.replaceAllMapped(_slashed, (found) => '${found[1]}${found[2]}');

/// The words of [text] in lower case; a word of 4 letters or more loses its
/// last `s`.
Set<String> commonsWords(String text) => {
  for (final word in tokenize(_squash(text)))
    if (!_stop.contains(word))
      if (lengthOf(word) >= 4 && word.endsWith('s'))
        word.substring(0, word.length - 1)
      else
        word,
};

Json _infoOf(Json page) => switch (page['imageinfo']) {
  [final Json first, ...] => first,
  _ => {},
};

/// A page that fits: whether a word is missing in its title, how many are
/// there, and its place in the answer.
typedef _Rank = ({bool isLoose, int hits, int place, Json page});

int _compare(_Rank a, _Rank b) {
  if (a.isLoose != b.isLoose) return a.isLoose ? 1 : -1;
  return a.hits != b.hits ? b.hits - a.hits : a.place - b.place;
}

/// Null when a word of [term] is nowhere on [page].
_Rank? _rank(String term, Json page) {
  final wanted = commonsWords(term);
  if (wanted.isEmpty) return null;
  final title = commonsWords(page['title']! as String);
  final hits = wanted.intersection(title).length;
  final isLoose = hits < wanted.length;
  if (isLoose) {
    final info = _infoOf(page);
    final more = commonsWords(
      '${commonsField(info, 'ImageDescription')} '
      '${commonsField(info, 'Categories')}',
    );
    if (!title.union(more).containsAll(wanted)) return null;
  }
  final place = page['index'] as int? ?? 99;
  return (isLoose: isLoose, hits: hits, place: place, page: page);
}

/// Commons.
class Commons {
  /// [fetch] gets an address; [wait] waits before a new try.
  const new({this.fetch = commonsGet, this.wait = Future.delayed});

  /// Gets an address.
  final Fetch fetch;

  /// Waits.
  final Future<void> Function(Duration time) wait;

  /// The pages for the search [words]; throws a [CommonsRefusal].
  ///
  /// Commons refuses with HTTP 200 and an `error`, most often
  /// `cirrussearch-too-busy-error`, which comes at random: a later try is
  /// answered. Taken for "no pages", it hid most pictures.
  Future<List<Json>> _ask(String words) async {
    final query = urlQuery({
      'action': 'query',
      'format': 'json',
      'generator': 'search',
      'gsrsearch': '$words filetype:bitmap|drawing',
      'gsrnamespace': '6',
      'gsrlimit': '8',
      'prop': 'imageinfo',
      'iiprop': 'url|mime|extmetadata',
      'iiurlwidth': '800',
    });
    var code = '';
    for (final time in [...commonsWaits, null]) {
      final said = pythonJsonDecodeBytes(await fetch('$commonsApi?$query'));
      if (said is! Json) break;
      if (!said.containsKey('error')) {
        return switch (said) {
          {'query': {'pages': final Json pages}} => [
            ...pages.values.whereType<Json>(),
          ],
          _ => [],
        };
      }
      code = switch (said['error']) {
        {'code': final value} => pythonStrOf(value),
        _ => 'unknown error',
      };
      if (time == null || !code.contains('busy')) break;
      await wait(time);
    }
    throw CommonsRefusal(code);
  }

  /// First by title: Commons answers that even when its search of whole texts
  /// is too busy, and a title is what [search] wants.
  Future<List<Json>> _pages(String term) async {
    final words = [
      for (final word in splitWords(term.replaceAll('"', ' ')))
        if (!_stop.contains(pythonLower(word))) 'intitle:$word',
    ];
    final titled = words.isEmpty ? const <Json>[] : await _ask(words.join(' '));
    return titled.isEmpty ? await _ask(term) : titled;
  }

  /// The best file for [term], or null.
  ///
  /// Commons wants every word to match, so a long term loses its last word, one
  /// at a time down to two, until something comes back. A page counts only when
  /// every word is whole in its title, description or categories: a near miss
  /// of the search ("electromagnetic radiations" for "electromagnet") would
  /// look right. A page with all of them in its title ends the search; another
  /// is kept while shorter ones are tried. What is still wrong is seen by the
  /// model that looks at the picture.
  Future<CommonsFile?> search(String term) async {
    final words = splitWords(_squash(term));
    final least = words.length < 2 ? words.length : 2;
    CommonsFile? fallback;
    for (var count = words.length; count >= least && count > 0; count--) {
      final short = words.take(count).join(' ');
      final List<Json> pages;
      try {
        pages = await _pages(short);
      } on CommonsRefusal {
        if (fallback == null) rethrow;
        break;
      }
      final ranked = [
        // Pages of one place stay in the order of the answer.
        for (final page in pages) ?_rank(short, page),
      ];
      for (final (:isLoose, hits: _, place: _, :page) in _sorted(ranked)) {
        final info = _infoOf(page);
        if (!_types.contains(info['mime'])) continue;
        if (!pythonTruthOf(info['thumburl'])) continue;
        final found = (title: page['title']! as String, info: info);
        if (!isLoose) return found;
        fallback ??= found;
      }
    }
    return fallback;
  }
}

/// Dart's own sort may swap two that are equal.
List<_Rank> _sorted(List<_Rank> ranked) {
  final order = [for (final (at, rank) in ranked.indexed) (at, rank)]
    ..sort((a, b) {
      final by = _compare(a.$2, b.$2);
      return by == 0 ? a.$1 - b.$1 : by;
    });
  return [for (final (_, rank) in order) rank];
}
