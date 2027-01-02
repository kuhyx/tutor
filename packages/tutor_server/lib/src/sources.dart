/// Checks that the excerpt of a card really is on the page it names.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart' show unescapeHtml;
import 'package:tutor_core/tutor_core.dart';
import 'package:tutor_server/src/html_text.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// A downloaded page: what it holds, and the type that its host says.
typedef Page = ({List<int> body, String type});

/// A page could not be had.
class FetchError implements Exception {
  /// With the reason.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

// Marks of footnotes, as in Wikipedia: "[12]", "[a]", "[citation needed]".
final RegExp _footnote = pythonRegExp(
  r'\[\s*(?:\d+|[a-z]|citation needed|note \d+)\s*\]',
);
final RegExp _space = pythonRegExp(r'\s+');
final _typography = RegExp(
  '[\u2018\u2019\u201c\u201d\u2013\u2014\u2212\u00a0\u00ad]',
);
const _plainSigns = {
  '\u2018': "'",
  '\u2019': "'",
  '\u201c': '"',
  '\u201d': '"',
  '\u00a0': ' ',
  '\u00ad': '',
};

/// [text] with one form for quotes, dashes, spaces, case and accents.
String normaliseSource(String text) {
  final plain = unorm
      .nfc(unescapeHtml(text))
      .replaceAllMapped(_typography, (sign) => _plainSigns[sign[0]] ?? '-')
      .replaceAll(_footnote, '')
      .replaceAll(_space, ' ');
  return unorm.nfc(casefold(pythonStrip(plain)));
}

/// The pages that cards were written from, each fetched once.
class Sources {
  /// Keeps the text of each page in [cache].
  new(this.cache, {required this.warn, Future<Page> Function(String url)? get})
    : _get = get ?? _download;

  /// That of the user; `TUTOR_SOURCE_CACHE` moves it.
  factory ofUser({required void Function(String) warn}) {
    final env = Platform.environment;
    final said = env['TUTOR_SOURCE_CACHE'] ?? '';
    return Sources(
      Directory(said.isEmpty ? '${env['HOME']}/.cache/tutor/sources' : said),
      warn: warn,
    );
  }

  /// The folder with one text for each page.
  final Directory cache;

  /// Gets what went wrong.
  final void Function(String) warn;

  final Future<Page> Function(String url) _get;

  File _file(String url) => File(
    '${cache.path}/'
    '${sha256.convert(utf8.encode(url)).toString().substring(0, 24)}',
  );

  /// Whether the text of [url] is kept.
  bool isCached(String url) => _file(url).existsSync();

  /// The plain text of [url]. Throws a [FetchError].
  Future<String> pageText(String url) async {
    final file = _file(url);
    if (file.existsSync()) return _read(file);
    final (:body, :type) = await _get(url);
    final isPdf =
        type == 'application/pdf' ||
        (body.length > 3 && latin1.decode(body.sublist(0, 4)) == '%PDF');
    return _keep(
      file,
      isPdf
          ? await _pdfText(body)
          : htmlText(utf8.decode(body, allowMalformed: true)),
    );
  }

  /// Keeps [text] for [url], unless one is kept; gives the kept one.
  ///
  /// For a page whose text came from the site itself: the model writes from
  /// the same text that the check reads.
  String seedText(String url, String text) {
    final file = _file(url);
    return file.existsSync() ? _read(file) : _keep(file, text);
  }

  // Python reads each end of a line as `\n`.
  static String _read(File file) =>
      pythonReadText(file.path) ??
      (throw FetchError('${file.path} is not UTF-8'));

  static String _keep(File file, String text) {
    file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
    return text;
  }

  /// Why [excerpt] does not prove the card [id]; null when it is on [url].
  Future<String?> checkExcerpt(String id, String url, String excerpt) async {
    final String text;
    try {
      text = await pageText(url);
    } on FetchError catch (error) {
      warn('$id: cannot fetch $url: $error');
      return 'cannot fetch: $error';
    }
    return normaliseSource(text).contains(normaliseSource(excerpt))
        ? null
        : 'excerpt not found in the page text';
  }

  static Future<Page> _download(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..userAgent =
          'plc-lab-source-check/0.1 (https://github.com/kuhyx/plc-lab)';
    try {
      final request = await client.getUrl(Uri.parse(url));
      final answer = await request.close().timeout(const Duration(seconds: 30));
      if (answer.statusCode >= 400) {
        throw FetchError(
          'HTTP Error ${answer.statusCode}: ${answer.reasonPhrase}',
        );
      }
      final body = await answer
          .timeout(const Duration(seconds: 30))
          .expand((part) => part)
          .toList();
      return (body: body, type: answer.headers.contentType?.mimeType ?? '');
    } on FetchError {
      rethrow;
    } on Exception catch (error) {
      throw FetchError('$error');
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _pdfText(List<int> body) async {
    final Process run;
    try {
      run = await Process.start('pdftotext', ['-', '-']);
    } on ProcessException catch (error) {
      throw FetchError('$error');
    }
    final (out, err) = (
      run.stdout.transform(const Utf8Decoder(allowMalformed: true)).join(),
      run.stderr.transform(const Utf8Decoder(allowMalformed: true)).join(),
    );
    try {
      run.stdin.add(body);
      await run.stdin.close();
    } on IOException catch (error) {
      // It stopped before the end; its exit code says so.
      throw FetchError('pdftotext: $error');
    }
    final code = await run.exitCode;
    if (code != 0) throw FetchError('pdftotext ended with $code: ${await err}');
    return await out;
  }
}
