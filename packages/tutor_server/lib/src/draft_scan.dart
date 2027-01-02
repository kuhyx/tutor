/// The text of a reply while the model still writes it; only to show it.
///
/// A reply comes as the pieces of one JSON object. The text is shown only once
/// `images` is known to be empty: a reply that asks for pictures may be written
/// anew after the check of the pictures.
library;

import 'dart:convert';

/// Whether a reply asks for pictures, as far as it was read.
enum Pictures {
  /// Not read yet.
  unknown,

  /// It asks for none.
  none,

  /// It asks for some.
  some,
}

// An escape that is cut at the end: its slashes, then `u` with up to three hex
// digits, or a first half whose second half has not come yet.
final _cut = RegExp(
  r'(\\+)(?:u[0-9a-fA-F]{0,3}|u[dD][89abAB][0-9a-fA-F]{2})?$',
);
final _control = RegExp(r'[\x00-\x1f]');

String _whole(String partial) {
  var raw = partial;
  // `\ud83d\` is cut twice: first the slash, then the first half.
  while (true) {
    final found = _cut.firstMatch(raw);
    // An even count of slashes is text, so nothing is cut.
    if (found == null || found[1]!.length.isEven) return raw;
    raw = raw.substring(0, found.start + found[1]!.length - 1);
  }
}

/// Reads one reply as it comes.
class DraftScanner {
  /// Nothing is read yet; [warn] gets what went wrong.
  new({required this.warn});

  /// Gets what went wrong.
  final void Function(String) warn;

  final _values = <String, int>{};
  String _text = '';
  int? _messageEnd;
  int _at = 0;
  int _depth = 0;
  int _stringStart = 0;
  String? _key;
  bool _inString = false;
  bool _isEscaped = false;
  bool _isKey = false;
  bool _expectsKey = false;
  bool _awaitsValue = false;

  /// Reads one more piece of the JSON text.
  void feed(String piece) {
    _text += piece;
    for (; _at < _text.length; _at++) {
      _inString ? _inText(_text[_at]) : _outside(_text[_at]);
    }
  }

  void _inText(String sign) {
    if (_isEscaped) {
      _isEscaped = false;
    } else if (sign == r'\') {
      _isEscaped = true;
    } else if (sign == '"') {
      _inString = false;
      if (_isKey) {
        _key = jsonDecode(_text.substring(_stringStart, _at + 1)) as String;
      } else if (_stringStart == _values['message']) {
        _messageEnd = _at;
      }
    }
  }

  void _outside(String sign) {
    if (_awaitsValue && sign.trim().isNotEmpty) {
      if (_key case final key?) _values[key] = _at;
      _awaitsValue = false;
    }
    switch (sign) {
      case '"':
        _inString = true;
        _stringStart = _at;
        _isKey = _depth == 1 && _expectsKey;
        if (_isKey) _expectsKey = false;
      case '{' || '[':
        _depth++;
        _expectsKey = sign == '{' && _depth == 1;
      case '}' || ']':
        _depth--;
      case ',' when _depth == 1:
        _expectsKey = true;
      case ':' when _depth == 1:
        _awaitsValue = true;
    }
  }

  /// Whether the reply asks for pictures, as far as it was read.
  Pictures get pictures {
    final start = _values['images'];
    if (start == null) return Pictures.unknown;
    final rest = _text.substring(start).trimLeft();
    if (rest.startsWith('null')) return Pictures.none;
    if (!rest.startsWith('[')) return Pictures.unknown;
    final inner = rest.substring(1).trimLeft();
    if (inner.isEmpty) return Pictures.unknown;
    return inner.startsWith(']') ? Pictures.none : Pictures.some;
  }

  /// The `message` so far; empty until the reply is known to ask for none.
  String get draft {
    final start = _values['message'];
    if (start == null || pictures != Pictures.none || _text[start] != '"') {
      return '';
    }
    final raw = _whole(_text.substring(start + 1, _messageEnd ?? _text.length));
    // The model may put a bare line end into a text; Dart reads only escapes.
    final clean = raw.replaceAllMapped(
      _control,
      (sign) =>
          '\\u${sign[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
    );
    try {
      return jsonDecode('"$clean"') as String;
    } on FormatException catch (error) {
      warn('draft text not readable yet: $error');
      return '';
    }
  }
}
