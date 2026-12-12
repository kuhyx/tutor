/// Card text split into words and LaTeX math, as MathText draws it, and
/// how wide inline math draws for the phone-page estimate (card_rules).
///
/// `$...$` is inline math, `$$...$$` math on its own line. A single `$`
/// opens math only when a non-space follows it and closes it only after a
/// non-space, with no digit right after (pandoc's rule), so "costs $5 or
/// $10" stays words; `\$` is a plain dollar. tutor/math_parts.py is the
/// same code; both pass the math rows of contract/card_fit.json.
library;

import 'package:flutter/foundation.dart';

/// One run of card text: words, or TeX to draw.
@immutable
class MathPart {
  /// A run of [text]; [tex] for math, [display] for a `$$` line.
  const new(this.text, {this.tex = false, this.display = false});

  /// The words, or the TeX source without its dollars.
  final String text;

  /// Math, not words.
  final bool tex;

  /// `$$...$$`: its own line.
  final bool display;

  @override
  bool operator ==(Object other) =>
      other is MathPart &&
      other.text == text &&
      other.tex == tex &&
      other.display == display;

  @override
  int get hashCode => Object.hash(text, tex, display);

  @override
  String toString() => display ? '\$\$$text\$\$' : (tex ? '\$$text\$' : text);
}

final _digit = RegExp(r'\d');
final _space = RegExp(r'\s');

/// Where the inline math opened just before [from] closes, or null.
int? _closing(String text, int from) {
  if (from >= text.length || _space.hasMatch(text[from])) return null;
  for (var j = from; j < text.length; j++) {
    if (text[j] == r'\') {
      j++; // an escaped character (`\$`, `\\`) is TeX, never the end
      continue;
    }
    if (text[j] != r'$' || j == from) continue;
    final spaced = _space.hasMatch(text[j - 1]);
    final digit = j + 1 < text.length && _digit.hasMatch(text[j + 1]);
    if (!spaced && !digit) return j;
  }
  return null;
}

/// [text] split into words and math, in order (empty runs left out).
List<MathPart> mathParts(String text) {
  final parts = <MathPart>[];
  final words = StringBuffer();
  void flush() {
    if (words.isNotEmpty) parts.add(MathPart(words.toString()));
    words.clear();
  }

  var i = 0;
  while (i < text.length) {
    if (text.startsWith(r'\$', i)) {
      words.write(r'$');
      i += 2;
      continue;
    }
    if (text.startsWith(r'$$', i)) {
      final end = text.indexOf(r'$$', i + 2);
      final tex = end < 0 ? '' : text.substring(i + 2, end).trim();
      if (tex.isNotEmpty) {
        flush();
        parts.add(MathPart(tex, tex: true, display: true));
        i = end + 2;
        continue;
      }
    } else if (text[i] == r'$') {
      final end = _closing(text, i + 1);
      if (end != null) {
        flush();
        parts.add(MathPart(text.substring(i + 1, end), tex: true));
        i = end + 1;
        continue;
      }
    }
    words.write(text[i]);
    i++;
  }
  flush();
  return parts;
}

/// Commands that only set a style, a size or a layout: they draw nothing
/// of their own (their argument still counts).
const kSilentTex = {
  'left', 'right', 'big', 'Big', 'bigg', 'Bigg', 'bigl', 'bigr', //
  'Bigl', 'Bigr', 'middle', 'mathbf', 'mathrm', 'mathit', 'mathbb', //
  'mathcal', 'mathsf', 'mathtt', 'mathfrak', 'boldsymbol', 'text', //
  'textbf', 'textit', 'textrm', 'operatorname', 'frac', 'dfrac', //
  'tfrac', 'displaystyle', 'textstyle', 'limits', 'nolimits', 'hat', //
  'bar', 'vec', 'tilde', 'dot', 'ddot', 'overline', 'underline', //
  'widehat', 'widetilde', 'mathop', 'mathbin', 'mathrel',
};

final _command = RegExp(r'\\([A-Za-z]+|[\s\S])');
const _spacing = {',', ';', ':', '!', ' '};
final _dropped = RegExp(r'[{}^_&\s]');

/// Inline [tex] as the characters it takes on a line (at least one): a
/// command is one character, a [kSilentTex] command or a thin space none;
/// braces, `^`, `_`, `&` and spaces none. So `\frac{a}{b}` counts as `ab`,
/// wider than it draws: the estimate errs tall.
String shownTex(String tex) {
  final out = tex
      .replaceAllMapped(_command, (m) {
        final name = m.group(1)!;
        return kSilentTex.contains(name) || _spacing.contains(name) ? '' : 'x';
      })
      .replaceAll(_dropped, '');
  return out.isEmpty ? 'x' : out;
}
