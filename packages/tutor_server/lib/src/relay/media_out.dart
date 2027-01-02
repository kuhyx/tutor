/// Pictures and diagrams as the database carries them (`DOCS-contract.md` §8).
///
/// Nothing binary goes there. A picture is the address of its Commons thumbnail
/// with its attribution; a diagram is its SVG, small, and only when it holds no
/// script and nothing that refers outside of it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/crop.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

// Commons serves thumbnails from both hosts.
const _hosts = [
  'https://upload.wikimedia.org/',
  'https://thumb.wikimedia.org/',
];
const int _maxSvg = 8 * 1024;
const _maxDiagrams = 2;
const _maxField = 500;
const _fields = [
  'title',
  'author',
  'licence',
  'licence_url',
  'page_url',
  'term',
];
final _name = RegExp(r'^[0-9a-f]{16}-[0-9]\.svg$');
final RegExp _forbidden = pythonRegExp(
  r'<\s*script|<\s*foreignObject|\bon\w+\s*=',
  ignoreCase: true,
);
final RegExp _reference = pythonRegExp(
  r'''\bhref\s*=\s*["']([^"']*)["']''',
  ignoreCase: true,
);

/// A solid line as `stroke-dasharray:-`, which flutter_svg cannot read: it then
/// draws nothing at all. Solid is the default, so the property can go.
final RegExp _solid = pythonRegExp(r'stroke-dasharray\s*:\s*-\s*;?');

/// The node of the picture [raw] of a message.
///
/// Its address is the one that was cached, or what [resolve] finds for its
/// page; without one the app shows only the attribution and the link.
Future<Json> pictureNode(
  Json raw,
  Future<String?> Function(String page) resolve,
) async {
  final node = <String, Object?>{
    for (final key in _fields) key: firstChars(textOr(raw[key]), _maxField),
  };
  final cached = textOr(raw['url']);
  final found = cached.isNotEmpty
      ? cached
      : await resolve(node['page_url']! as String) ?? '';
  final url = found.split('?').first; // Commons adds utm_* to it
  if (_hosts.any(url.startsWith)) node['url'] = url;
  if (cropBox(raw['crop'], 1) case final part?) node['crop'] = part;
  return node;
}

/// Whether [svg] has no script, no handler and no reference outside of it.
bool isSafeSvg(String svg) =>
    !_forbidden.hasMatch(svg) &&
    _reference.allMatches(svg).every((found) => found[1]!.startsWith('#'));

Json? _diagram(
  Directory folder,
  String name,
  String title,
  void Function(String) warn,
) {
  if (!_name.hasMatch(name)) return null;
  final String svg;
  try {
    svg = File('${folder.path}/$name').readAsStringSync();
  } on FileSystemException catch (error) {
    warn('diagram $name not published: ${error.message}');
    return null;
  }
  if (utf8.encode(svg).length > _maxSvg || !isSafeSvg(svg)) {
    warn('diagram $name not published: too big or unsafe');
    return null;
  }
  return {
    'title': firstChars(title, _maxField),
    'svg': svg.replaceAll(_solid, ''),
  };
}

/// The diagrams of [message] that may be published, two at most, from [folder].
List<Json> diagramNodes(
  Json message,
  Directory folder, {
  required void Function(String) warn,
}) {
  final title = textOr(message['diagram_title']);
  final names = message['diagrams'];
  return [
    for (final name in names is List ? names : const <Object?>[])
      ?_diagram(folder, pythonStrOf(name), title, warn),
  ].take(_maxDiagrams).toList();
}
