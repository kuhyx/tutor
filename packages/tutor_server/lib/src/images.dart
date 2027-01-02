/// Pictures of Wikimedia Commons with their credit.
///
/// Two caches on disk, shared with the Python server:
/// - `terms/<hash of the words>.json`: what the words led to, or that they led
///   to nothing. A miss is asked again after [missLife]; a failure of the
///   network is not kept.
/// - `<hash of the file name>.jpg|png`: the small picture, so two terms that
///   lead to one file share it.
///
/// The older form (`<hash of the words>.json`) is read, never written.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/commons.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// How long "no picture" holds: Commons gains files.
const missLife = Duration(days: 1);

/// The folder of the pictures; `TUTOR_IMAGE_CACHE` moves it.
Directory imageFolder([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final said = env['TUTOR_IMAGE_CACHE'] ?? '';
  return Directory(said.isEmpty ? '${env['HOME']}/.cache/tutor/images' : said);
}

/// A picture on disk and the credit that it is shown with.
class CommonsImage {
  /// The picture [title], found for [term].
  const new({
    required this.term,
    required this.title,
    required this.file,
    required this.author,
    required this.licence,
    required this.licenceUrl,
    required this.pageUrl,
    this.url = '',
  });

  /// From the cache; a field that is missing throws.
  factory of(Json raw) => CommonsImage(
    term: raw['term']! as String,
    title: raw['title']! as String,
    file: raw['file']! as String,
    author: raw['author']! as String,
    licence: raw['licence']! as String,
    licenceUrl: raw['licence_url']! as String,
    pageUrl: raw['page_url']! as String,
    url: raw['url'] as String? ?? '',
  );

  /// The words that led to it.
  final String term;

  /// Its name on Commons.
  final String title;

  /// Its name in the folder, served below `/media/`.
  final String file;

  /// Who made it.
  final String author;

  /// The name of its licence.
  final String licence;

  /// The text of its licence.
  final String licenceUrl;

  /// Its page on Commons.
  final String pageUrl;

  /// The small picture on Commons, which the phone loads; empty in old caches.
  final String url;

  /// As the app and the cache take it.
  Json get json => {
    'term': term,
    'title': title,
    'file': file,
    'author': author,
    'licence': licence,
    'licence_url': licenceUrl,
    'page_url': pageUrl,
    'url': url,
  };
}

String _key(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 16);

/// The pictures on disk, and the way to new ones.
class Images {
  /// Keeps the pictures in [folder].
  new(this.folder, {this.commons = const Commons(), DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// The pictures.
  final Directory folder;

  /// Where new ones come from.
  final Commons commons;

  final DateTime Function() _clock;

  double get _now => secondsOf(_clock());

  /// Other processes read the folder, so a file appears whole.
  void _write(String name, List<int> bytes) {
    final file = File('${folder.path}/$name');
    file.parent.createSync(recursive: true);
    File('${file.parent.path}/.${file.uri.pathSegments.last}.$pid.tmp')
      ..writeAsBytesSync(bytes)
      ..renameSync(file.path);
  }

  static String _record(String term) =>
      'terms/${_key(splitWords(pythonLower(term)).join(' '))}.json';

  bool _has(CommonsImage image) =>
      File('${folder.path}/${image.file}').existsSync();

  Json? _read(String name) {
    final file = File('${folder.path}/$name');
    if (!file.existsSync()) return null;
    return pythonJsonDecodeBytes(file.readAsBytesSync())! as Json;
  }

  /// What is known of [term]; null when Commons must be asked.
  ({CommonsImage? image})? _known(String term) {
    final entry = _read(_record(term));
    if (entry != null) {
      if (entry['image'] case final Json raw) {
        final image = CommonsImage.of(raw);
        if (_has(image)) return (image: image);
      } else {
        final age = _now - pythonFloatOf(entry['at'])!;
        return age < missLife.inSeconds ? (image: null) : null;
      }
    }
    final old = _read('${_key(pythonLower(term))}.json');
    if (old == null) return null;
    final image = CommonsImage.of(old);
    return _has(image) ? (image: image) : null;
  }

  void _remember(String term, CommonsImage? image, double now) => _write(
    _record(term),
    utf8.encode(pythonJsonEncode({'at': now, 'image': image?.json})),
  );

  /// The best picture for [term]; each term and each file is got once.
  ///
  /// Throws an [IOException] when Commons does not answer.
  Future<CommonsImage?> find(String term) async {
    final now = _now;
    if (_known(term) case final known?) return known.image;
    final hit = await commons.search(term);
    if (hit == null) {
      _remember(term, null, now);
      return null;
    }
    final info = hit.info;
    final small = info['thumburl']! as String;
    final title = hit.title.startsWith('File:')
        ? hit.title.substring('File:'.length)
        : hit.title;
    final isPng = pythonLower(small).split('?').first.endsWith('.png');
    final name = '${_key(title)}${isPng ? '.png' : '.jpg'}';
    if (!File('${folder.path}/$name').existsSync()) {
      _write(name, await commons.fetch(small));
    }
    String credit(String key) => switch (commonsField(info, key)) {
      '' => 'see file page',
      final said => said,
    };
    final image = CommonsImage(
      term: term,
      title: title,
      file: name,
      author: credit('Artist'),
      licence: credit('LicenseShortName'),
      licenceUrl: commonsField(info, 'LicenseUrl'),
      pageUrl: info['descriptionurl'] as String? ?? '',
      url: small,
    );
    _remember(term, image, now);
    return image;
  }

  /// [image] as the model takes it.
  Json block(CommonsImage image) {
    final bytes = File('${folder.path}/${image.file}').readAsBytesSync();
    return {
      'type': 'image',
      'source': {
        'type': 'base64',
        'media_type': _typeOf(bytes),
        'data': base64Encode(bytes),
      },
    };
  }
}

/// The real type: a small picture named `.jpg` may be another one.
String _typeOf(List<int> bytes) {
  final start = latin1.decode(bytes.take(12).toList());
  if (start.startsWith('\u0089PNG')) return 'image/png';
  if (start.startsWith('RIFF') && start.endsWith('WEBP')) return 'image/webp';
  return start.startsWith('GIF8') ? 'image/gif' : 'image/jpeg';
}
