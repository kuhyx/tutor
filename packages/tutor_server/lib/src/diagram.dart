/// Circuits drawn by code from a small spec; the model never draws.
///
/// Each circuit is one loop: the source up the left side, the elements along
/// the top, and a wire back. The kinds are a closed set, so no markup of the
/// model is ever on the page. The names are those of the Python server, and a
/// file that is there is not drawn again.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn_schema.dart';

const _mostCircuits = 2;
const _mostElements = 6;

/// The length of one element in points.
const _step = 108;

/// The spec cannot be drawn; the tutor reads why.
class DiagramError implements Exception {
  /// Because of [message].
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

// Each is drawn in the middle of a wire from (0,0) to (108,0), y down.
const _wires = 'M0 0H36M72 0H108';
const _round = '<circle cx="54" cy="0" r="18"/>';
const _lever = '<circle cx="39" cy="0" r="3"/><circle cx="69" cy="0" r="3"/>';
const _triangle = 'M0 0H45M45 -10V10L63 0ZM63 -10V10M63 0H108';
const Map<String, String> _shapes = {
  'dc_source': '$_round<path d="${_wires}M45 -5V5M58 0H68M63 -5V5"/>',
  'ac_source': '$_round<path d="${_wires}M43 0Q48.5 -12 54 0T65 0"/>',
  'switch': '$_lever<path d="M0 0H36M72 0H108M41 -2L66 -16"/>',
  'relay_contact': '$_lever<path d="M0 0H36M72 0H108M41 -2L66 -16"/>',
  'push_button':
      '$_lever<path d="M0 0H36M72 0H108M38 -10H70M54 -10V-20M48 -20H60"/>',
  'resistor':
      '<path d="${_wires}M36 0L39 -9L45 9L51 -9L57 9L63 -9L69 9L72 0"/>',
  'lamp':
      '$_round<path d="${_wires}M41.3 -12.7L66.7 12.7M41.3 12.7L66.7 -12.7"/>',
  'led':
      '<path d="${_triangle}M58 -14L66 -24M61 -24H66V-19M66 -11L74 -21 '
      'M69 -21H74V-16"/>',
  'coil':
      '<path d="${_wires}M36 0A6 7 0 0 1 48 0A6 7 0 0 1 60 0A6 7 0 0 1 72 0"/>',
  'capacitor': '<path d="M0 0H50M50 -11V11M58 -11V11M58 0H108"/>',
  'diode': '<path d="$_triangle"/>',
  'fuse': '<path d="M0 0H108M36 -8H72V8H36Z"/>',
  'motor':
      '$_round<path d="$_wires"/> '
      '<text x="54" y="5" text-anchor="middle">M</text>',
};

List<Json> _circuitsOf(Object? spec) {
  final raw = spec is Json ? spec['circuits'] : null;
  if (raw is! List<Object?> || raw.isEmpty || raw.length > _mostCircuits) {
    throw const DiagramError('diagram needs 1-$_mostCircuits circuits');
  }
  return [for (final one in raw) _circuit(one)];
}

Json _circuit(Object? raw) {
  final elements = raw is Json ? raw['elements'] ?? const <Object?>[] : null;
  if (raw is! Json || elements is! List<Object?>) {
    throw const DiagramError(
      'each circuit must be an object with an elements list',
    );
  }
  if (elements.length > _mostElements) {
    throw const DiagramError('at most $_mostElements elements per circuit');
  }
  for (final item in [raw['source'], ...elements]) {
    final kind = item is Json ? item['kind'] : null;
    if (!elementKinds.contains(kind)) {
      throw DiagramError(
        'unknown element kind ${reprOf(kind)}; use one of '
        '(${elementKinds.map(reprOf).join(', ')})',
      );
    }
  }
  return {...raw, 'elements': elements};
}

String _label(Object? item) => textOr((item! as Json)['label']);

String _text(num x, num y, String words, String anchor) =>
    '<text x="$x" y="$y" text-anchor="$anchor">'
    '${const HtmlEscape().convert(words)}</text>';

String _element(int at, Json item) =>
    '<g transform="translate(${at * _step} -$_step)">'
    '${_shapes[item['kind']]}</g>';

String _draw(Json circuit) {
  final elements = circuit['elements']! as List<Object?>;
  final source = circuit['source']! as Json;
  final name = textOr(circuit['name']);
  // About 6 points for a letter of 11.
  final left = 30 + 6 * lengthOf(_label(source));
  final wide = elements.length * _step;
  final right = max(wide, 6 * lengthOf(name)) + 50;
  final parts = [
    '<g transform="rotate(-90)">${_shapes[source['kind']]}</g>',
    _text(-26, -50, _label(source), 'end'),
    for (final (at, item) in elements.indexed) ...[
      _element(at, item! as Json),
      _text(at * _step + 54, -_step - 30, _label(item), 'middle'),
    ],
    '<path d="M$wide -${_step}V0H0"/>',
    if (name.isNotEmpty) _text(wide / 2, 24, name, 'middle'),
  ];
  return '<svg xmlns="http://www.w3.org/2000/svg" '
      'width="${left + right}pt" height="190pt" '
      'viewBox="-$left -155 ${left + right} 190"> '
      '<style>path,circle{fill:none;stroke:black;stroke-width:2; '
      'stroke-linecap:round;stroke-linejoin:round} '
      'text{font:11px sans-serif;fill:black}</style>'
      '${parts.join()}</svg>';
}

/// The drawn circuits on disk.
class Diagrams {
  /// In [folder].
  const new(this.folder);

  /// In the cache of the user.
  factory ofUser([Map<String, String>? environment]) => Diagrams(
    Directory(
      '${(environment ?? Platform.environment)['HOME']}/.cache/tutor/diagrams',
    ),
  );

  /// Where they are; the page reads them below `/diagrams/`.
  final Directory folder;

  /// Draws each circuit of [spec] and gives the names of the files.
  List<String> render(Object? spec) {
    final circuits = _circuitsOf(spec);
    folder.createSync(recursive: true);
    final text = pythonJsonEncode(_sorted(spec));
    final digest = '${sha256.convert(utf8.encode(text))}'.substring(0, 16);
    return [
      for (final (at, circuit) in circuits.indexed)
        _written('$digest-$at.svg', circuit),
    ];
  }

  String _written(String name, Json circuit) {
    final file = File('${folder.path}/$name');
    if (!file.existsSync()) {
      File('${file.path}.tmp')
        ..writeAsStringSync(_draw(circuit))
        ..renameSync(file.path);
    }
    return name;
  }
}

Object? _sorted(Object? value) => switch (value) {
  final Json found => {
    for (final key in [...found.keys]..sort(compareByCodePoint))
      key: _sorted(found[key]),
  },
  final List<Object?> found => [...found.map(_sorted)],
  _ => value,
};
