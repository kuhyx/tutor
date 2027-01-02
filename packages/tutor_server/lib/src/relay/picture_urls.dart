/// The thumbnail of a Commons file page, asked once and then remembered: for
/// pictures that were cached before the relay and so have no address.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/commons.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/url_quote.dart';
import 'package:tutor_server/src/web_get.dart';

const _page = 'https://commons.wikimedia.org/wiki/';

/// Asks Commons for thumbnails and remembers the answers in a file.
class PictureUrls {
  /// In [file]; [fetch] gets a page of Commons.
  const new(this.file, {required this.warn, this.fetch = commonsGet});

  /// The one of the user, `~/.cache/tutor/commons_urls.json`.
  factory ofUser({
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final home = (environment ?? Platform.environment)['HOME'] ?? '';
    return PictureUrls(
      File('$home/.cache/tutor/commons_urls.json'),
      warn: warn,
    );
  }

  /// The address of each page; null for one without a thumbnail.
  final File file;

  /// Takes a line for what failed; the next time asks again.
  final void Function(String) warn;

  /// Gets an address.
  final Fetch fetch;

  Json _known() {
    if (!file.existsSync()) return {};
    try {
      final read = pythonJsonDecode(file.readAsStringSync());
      return read is Json ? read : {};
    } on Exception {
      warn('${file.path} cannot be read; asking again');
      return {};
    }
  }

  Future<String?> _ask(String title) async {
    final query = urlQuery({
      'action': 'query',
      'format': 'json',
      'titles': title,
      'prop': 'imageinfo',
      'iiprop': 'url',
      'iiurlwidth': '800',
    });
    final read = jsonDecode(utf8.decode(await fetch('$commonsApi?$query')));
    if (read case {'query': {'pages': final Json pages}}) {
      for (final page in pages.values) {
        if (page case {'imageinfo': [{'thumburl': final String url}, ...]}
            when url.isNotEmpty) {
          return url;
        }
      }
    }
    return null;
  }

  /// The thumbnail of the file [page]; null when there is none or it is not
  /// known now.
  Future<String?> of(String page) async {
    if (!page.startsWith(_page)) return null;
    final known = _known();
    if (known.containsKey(page)) return known[page] as String?;
    final String? url;
    try {
      url = await _ask(urlUnquote(page.substring(_page.length)));
    } on Exception catch (error) {
      warn('no address for $page: $error');
      return null;
    }
    final next = {..._known(), page: url}; // another one may be added by now
    file.parent.createSync(recursive: true);
    File('${file.parent.path}/.${file.uri.pathSegments.last}.tmp')
      ..writeAsStringSync(pythonJsonEncode(next), flush: true)
      ..renameSync(file.path);
    return url;
  }
}
