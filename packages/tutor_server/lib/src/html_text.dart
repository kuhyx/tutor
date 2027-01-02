/// The visible text of a page, cut where Python's `HTMLParser` cuts it.
///
/// The excerpt of each card was checked against this text, so a space more or
/// less would fail cards that are right.
library;

import 'package:sql_drills/sql_drills.dart' show unescapeHtml;

const _hidden = {'script', 'style', 'noscript', 'template'};
// Their content is text, never tags; the last two still hold references.
const _raw = {'script', 'style', 'xmp', 'iframe', 'noembed', 'noframes'};
const _rawWithReferences = {'textarea', 'title'};

const _blank = r'\t\n\r\f ';
final _tagStart = RegExp('<[a-zA-Z]');
final _endStart = RegExp('</[a-zA-Z]');
final _name = RegExp('[a-zA-Z][^$_blank/>]*');
final _shortComment = RegExp('-?>');
final _commentEnd = RegExp('--!?>');

// The attributes as they are read one by one: a bare value may end in `/`,
// and then the tag does not close itself.
const _gap = '(?:[$_blank]|/(?!>))*';
final _named = RegExp('[a-zA-Z][^$_blank/>]*$_gap');
final _attribute = RegExp(
  '(?<=[\'"$_blank/])[^$_blank/>][^$_blank/=>]*'
  '(?:[$_blank]*=[$_blank]*'
  '(?:\'[^\']*\'|"[^"]*"|(?![\'"])[^>$_blank]*)'
  ')?$_gap',
);

// From the name of a tag to its `>`; a `>` inside quotes does not end it.
final _tag = RegExp(
  '[a-zA-Z][^$_blank/>]*'
  '[$_blank/]*'
  '(?:(?<=[\'"$_blank/])[^$_blank/>][^$_blank/=>]*'
  '(?:[$_blank]*=[$_blank]*'
  '(?:\'[^\']*\'|"[^"]*"|(?![\'"])[^>$_blank]*)'
  ')?'
  '[$_blank/]*'
  ')*'
  '>?',
);

/// The visible text of the page [html]; one space stands between two parts.
String htmlText(String html) => _Reader(html).read().join(' ');

class _Reader {
  new(this._html);

  final String _html;
  final List<String> _parts = [];
  int _hiddenDepth = 0;
  // The element that holds only text, while the reader is in it.
  String? _rawElement;

  List<String> read() {
    var at = 0;
    while (at < _html.length) {
      final next = _nextMark(at);
      if (next > at) _text(_html.substring(at, next));
      if (next == _html.length) break;
      at = _mark(next) ?? _html.length;
    }
    return _parts;
  }

  int _nextMark(int at) {
    final element = _rawElement;
    final found = element == null
        ? _html.indexOf('<', at)
        : element == 'plaintext'
        ? -1
        : _html.indexOf(
            RegExp('</$element(?=[$_blank/>])', caseSensitive: false),
            at,
          );
    return found < 0 ? _html.length : found;
  }

  void _text(String data) {
    if (_hiddenDepth > 0) return;
    final hasReferences =
        _rawElement == null || _rawWithReferences.contains(_rawElement);
    _parts.add(hasReferences ? unescapeHtml(data) : data);
  }

  /// Reads the markup at [at] and gives where it ends; null when it does not.
  int? _mark(int at) {
    if (_tagStart.matchAsPrefix(_html, at) != null) return _start(at);
    if (_html.startsWith('</', at)) return _end(at);
    if (_html.startsWith('<!--', at)) {
      final end =
          _shortComment.matchAsPrefix(_html, at + 4) ??
          _commentEnd.allMatches(_html, at + 4).firstOrNull;
      return end?.end;
    }
    if (_html.startsWith('<![CDATA[', at)) return _after(']]>', at + 9);
    if (_html.startsWith('<!', at) || _html.startsWith('<?', at)) {
      return _after('>', at + 2);
    }
    if (_hiddenDepth == 0) _parts.add('<');
    return at + 1;
  }

  int? _after(String mark, int from) {
    final found = _html.indexOf(mark, from);
    return found < 0 ? null : found + mark.length;
  }

  int? _start(int at) {
    final end = _closing(at + 1);
    if (end == null) return null;
    final name = _name.matchAsPrefix(_html, at + 1)![0]!.toLowerCase();
    var rest = _named.matchAsPrefix(_html, at + 1)!.end;
    while (rest < end) {
      final attribute = _attribute.matchAsPrefix(_html, rest);
      if (attribute == null) break;
      rest = attribute.end;
    }
    final close = rest < end ? _html.substring(rest, end).trim() : '';
    if (close != '>' && close != '/>') {
      // Python takes a tag that it cannot read for text.
      if (_hiddenDepth == 0) _parts.add(_html.substring(at, end));
      return end;
    }
    if (_hidden.contains(name)) _hiddenDepth++;
    if (close == '/>') {
      // `<script/>` starts and ends at once.
      _close(name);
    } else if (_raw.contains(name) ||
        _rawWithReferences.contains(name) ||
        name == 'plaintext') {
      _rawElement = name;
    }
    return end;
  }

  int? _end(int at) {
    if (_endStart.matchAsPrefix(_html, at) == null) {
      if (at + 2 == _html.length) {
        if (_hiddenDepth == 0) _parts.add('</');
        return null;
      }
      // `</>` is nothing, and `</ x>` a comment.
      return _after('>', at + 2);
    }
    final end = _closing(at + 2);
    if (end == null) return null;
    _close(_name.matchAsPrefix(_html, at + 2)![0]!.toLowerCase());
    _rawElement = null;
    return end;
  }

  void _close(String name) {
    if (_hidden.contains(name) && _hiddenDepth > 0) _hiddenDepth--;
  }

  int? _closing(int from) {
    final end = _tag.matchAsPrefix(_html, from)!.end;
    return _html[end - 1] == '>' ? end : null;
  }
}
