/// The literals of Python in a problem statement: `[1, None]`, `'ab'`.
library;

import 'package:python_compat/python_compat.dart';

/// The value of [text], read as JSON, else as a literal of Python.
///
/// Throws a [FormatException]. A tuple is a list, as it is in JSON.
Object? readValue(String text) {
  try {
    return pythonJsonDecode(text);
  } on FormatException {
    return _Literal(text).whole();
  }
}

class _Literal {
  new(this.text);

  final String text;
  int at = 0;

  static final _gap = RegExp(r'[ \t\r\n\f]*');
  static final _word = RegExp('(?:None|True|False)(?![A-Za-z0-9_])');
  static final _real = RegExp(
    r'[+-]?\s*(?:\d[\d_]*\.?\d*|\.\d+)(?:[eE][+-]?\d+)?(?![A-Za-z0-9_.])',
  );
  static final _string = RegExp(
    r"'((?:[^'\\\n]|\\.)*)'"
    r'|"((?:[^"\\\n]|\\.)*)"',
  );
  static final _escape = RegExp(
    r'\\(?:x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|(.))',
  );
  static const Map<String, bool?> _words = {
    'None': null,
    'True': true,
    'False': false,
  };
  static const _signs = {'n': '\n', 't': '\t', 'r': '\r', '0': '\x00'};

  Never _refuse() => throw FormatException('not a literal', text, at);

  void _skip() => at = _gap.matchAsPrefix(text, at)!.end;

  Match? _take(Pattern wanted) {
    _skip();
    final found = wanted.matchAsPrefix(text, at);
    if (found != null) at = found.end;
    return found;
  }

  Object? whole() {
    final value = _value();
    _skip();
    return at == text.length ? value : _refuse();
  }

  Object? _value() {
    if (_take(_word) case final word?) return _words[word[0]];
    if (_take(_real) case final number?) {
      final digits = number[0]!.replaceAll(RegExp(r'[\s_]'), '');
      return int.tryParse(digits) ??
          BigInt.tryParse(digits) ??
          double.tryParse(digits) ??
          _refuse();
    }
    final said = StringBuffer();
    final begin = at;
    for (var part = _take(_string); part != null; part = _take(_string)) {
      said.write(_plain(part[1] ?? part[2]!));
    }
    if (at > begin && '\'"'.contains(text[at - 1])) return '$said';
    if (_take('[') != null) return _items(']').$1;
    if (_take('(') != null) {
      final (items, comma) = _items(')');
      return items.length == 1 && !comma ? items.single : items;
    }
    if (_take('{') != null) return _pairs();
    return _refuse();
  }

  String _plain(String said) => said.replaceAllMapped(_escape, (found) {
    final code = found[1] ?? found[2];
    if (code != null) return String.fromCharCode(int.parse(code, radix: 16));
    final sign = found[3]!;
    return _signs[sign] ??
        (sign == r'\' || sign == '"' || sign == "'" ? sign : '\\$sign');
  });

  (List<Object?>, bool) _items(String close) {
    final items = <Object?>[];
    var comma = false;
    while (_take(close) == null) {
      if (items.isNotEmpty && !comma) _refuse();
      items.add(_value());
      comma = _take(',') != null;
    }
    return (items, comma);
  }

  Map<String, Object?> _pairs() {
    final found = <String, Object?>{};
    var comma = true;
    while (_take('}') == null) {
      final key = comma ? _value() : _refuse();
      if (key is! String || _take(':') == null) _refuse();
      found[key] = _value();
      comma = _take(',') != null;
    }
    return found;
  }
}
