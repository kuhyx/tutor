/// The card editor's local checks (curriculum §3 limits), so an obviously
/// bad card is caught before a `card_edit` round trip. The worker still
/// fetches the source and verifies the excerpt verbatim; only it can.
library;

import 'package:tutor_core/src/math_parts.dart';

/// Front word limit.
const kFrontWords = 25;

/// Back word limit.
const kBackWords = 30;

/// Mnemonic word limit (struggle §1; optional, one line).
const kMnemonicWords = 40;

/// Excerpt word range.
const kExcerptWords = (6, 40);

/// Words in [text].
int wordCount(String text) =>
    text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

/// Why the card cannot be sent; empty when it can.
List<String> cardProblems({
  required String front,
  required String back,
  required String source,
  required String excerpt,
  String mnemonic = '',
  String code = '',
}) {
  final (minEx, maxEx) = kExcerptWords;
  final f = wordCount(front);
  final b = wordCount(back);
  final e = wordCount(excerpt);
  final m = wordCount(mnemonic);
  final uri = Uri.tryParse(source.trim());
  return [
    if (f == 0 || f > kFrontWords) 'Front: 1-$kFrontWords words (has $f).',
    if (b == 0 || b > kBackWords) 'Back: 1-$kBackWords words (has $b).',
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty)
      'Source must be an https:// link.',
    if (e < minEx || e > maxEx)
      'Excerpt: $minEx-$maxEx words verbatim from the source (has $e).',
    if (m > kMnemonicWords || mnemonic.trim().contains('\n'))
      'Mnemonic: one line, <=$kMnemonicWords words (has $m).',
    ?measureCard(
      front: front,
      back: back,
      code: code,
      mnemonic: mnemonic,
      excerpt: excerpt,
      source: source,
    ).error,
  ];
}

// The phone page (card-code §2; tutor/card_fit.py holds the same numbers and
// both pass contract/card_fit.json). dp, 360x640 portrait, text scale 1.0.

/// Phone width.
const kPhoneWidth = 360;

/// Phone height.
const kPhoneHeight = 640;

/// Android's navigation bar (kept; the status bar is hidden).
const kNavBar = 48;

/// The answer bar: one 48 dp row + 12 dp earlier-grade marker + 4 dp.
const kAnswerBar = 64;

/// Review body padding, left and right.
const kBodyPadX = 8;

/// Review body padding, top and bottom.
const kBodyPadY = 4;

/// Card inner padding, every side.
const kCardPad = 12;

/// Content width: 320.
const int kContentWidth = kPhoneWidth - 2 * kBodyPadX - 2 * kCardPad;

/// Content height: 496.
const int kContentHeight =
    kPhoneHeight - kNavBar - kAnswerBar - 2 * kBodyPadY - 2 * kCardPad;

/// The answer side's budget: floor(496 x 0.85) = 421 (a 15% margin).
const int kPageBudget = kContentHeight * 85 ~/ 100;

/// Front: titleLarge, (line height, chars per line).
const kFrontStyle = (28, 28);

/// Back: bodyLarge.
const kBackStyle = (24, 38);

/// Mnemonic and excerpt: bodyMedium.
const kSmallStyle = (20, 44);

/// The source: one line (its host).
const kSourceLine = 20;

/// Code: monospace line height, never wrapped.
const kCodeLine = 16;

/// Code block padding: 8 above + 8 below.
const kCodePad = 16;

/// Code hard limit: lines.
const kCodeMaxLines = 10;

/// Code hard limit: characters per line.
const kCodeMaxChars = 40;

/// A tab counts (and shows) as this many characters.
const kTabChars = 4;

/// Gap of each answer-side field (front: none; the mnemonic is drawn above
/// the front, its gap under it).
const kFieldGaps = {
  'front': 0,
  'back': 16,
  'code': 8,
  'mnemonic': 8,
  'excerpt': 12,
  'source': 4,
};

/// Every refusal reads `too tall for a phone: <field>`.
const kTooTall = 'too tall for a phone';

/// Lines [text] takes wrapped greedily at [perLine] characters: each `\n`
/// starts a paragraph (an empty one is one line); a word longer than a line
/// takes ceil(len / perLine) whole lines of its own.
int wrappedLines(String text, int perLine) {
  var total = 0;
  for (final paragraph in text.split('\n')) {
    var used = 0;
    var count = 0;
    for (final word in paragraph.split(RegExp(r'\s+'))) {
      // An emoji is one character, as the server counts.
      final size = word.runes.length;
      if (size == 0) continue;
      if (size > perLine) {
        count += (used > 0 ? 1 : 0) + (size + perLine - 1) ~/ perLine;
        used = 0;
      } else if (used > 0 && used + 1 + size <= perLine) {
        used += 1 + size;
      } else {
        count += used > 0 ? 1 : 0;
        used = size;
      }
    }
    count += used > 0 ? 1 : 0;
    total += count > 0 ? count : 1;
  }
  return total;
}

/// The code block's lines as shown: trailing whitespace dropped, tabs 4.
List<String> codeLines(String code) {
  final trimmed = code.trimRight();
  if (trimmed.isEmpty) return const [];
  return trimmed.replaceAll('\t', ' ' * kTabChars).split('\n');
}

/// A card's answer side on the phone page.
class CardMeasure {
  /// A measure of [heights].
  const new(this.heights, {required this.codeOk});

  /// Each present field's height (absent fields left out), in [kFieldGaps]
  /// order.
  final Map<String, int> heights;

  /// Whether the code keeps the 10 x 40 limit.
  final bool codeOk;

  /// The total height in dp, gaps included.
  int get height =>
      heights.entries.fold(0, (sum, e) => sum + e.value + kFieldGaps[e.key]!);

  /// Whether the card shows whole on one page.
  bool get fits => codeOk && height <= kPageBudget;

  /// `too tall for a phone: <field>` (code first, else the tallest field,
  /// a tie: the earlier one), or null when the card fits.
  String? get error {
    if (fits) return null;
    var tallest = heights.keys.first;
    for (final e in heights.entries) {
      if (e.value > heights[tallest]!) tallest = e.key;
    }
    return '$kTooTall: ${codeOk ? tallest : 'code'}';
  }
}

/// Lines a `$$...$$` math line counts: a display fraction stands two tall.
const kDisplayLines = 2;

/// [wrappedLines] of card text as [mathParts] draws it: inline `$...$` math
/// is one word of [shownTex] characters (a drawn formula never breaks);
/// each `$$...$$` line counts [kDisplayLines], and the text around it is
/// wrapped on its own. Text without math counts exactly as [wrappedLines].
int shownLines(String text, int perLine) {
  final runs = mathParts(text);
  if (!runs.any((p) => p.tex)) return wrappedLines(text, perLine);
  final blocks = [StringBuffer()];
  var display = 0;
  for (final part in runs) {
    if (part.display) {
      display += kDisplayLines;
      blocks.add(StringBuffer());
    } else {
      blocks.last.write(part.tex ? shownTex(part.text) : part.text);
    }
  }
  if (display == 0) return wrappedLines(blocks.first.toString(), perLine);
  return display +
      blocks
          .map((b) => b.toString().trim())
          .where((b) => b.isNotEmpty)
          .fold(0, (sum, b) => sum + wrappedLines(b, perLine));
}

int _textHeight(String text, (int, int) style) =>
    shownLines(text, style.$2) * style.$1;

/// The answer side of a card with these fields (blank = absent).
CardMeasure measureCard({
  required String front,
  required String back,
  String code = '',
  String mnemonic = '',
  String excerpt = '',
  String source = '',
}) {
  final lines = codeLines(code);
  final heights = <String, int>{
    if (front.trim().isNotEmpty) 'front': _textHeight(front, kFrontStyle),
    if (back.trim().isNotEmpty) 'back': _textHeight(back, kBackStyle),
    if (lines.isNotEmpty) 'code': lines.length * kCodeLine + kCodePad,
    if (mnemonic.trim().isNotEmpty)
      'mnemonic': _textHeight(mnemonic, kSmallStyle),
    if (excerpt.trim().isNotEmpty)
      'excerpt': _textHeight('"$excerpt"', kSmallStyle),
    if (source.trim().isNotEmpty) 'source': kSourceLine,
  };
  final codeOk =
      lines.length <= kCodeMaxLines &&
      lines.every((line) => line.runes.length <= kCodeMaxChars);
  return CardMeasure(heights, codeOk: codeOk);
}

/// Host of [url] for a compact source link, or the url itself. A note that
/// another app's agent handed over (`tutor/teach.py`) is named instead:
/// `phd-roadmap/docs-design`.
String hostOf(String url) {
  final uri = Uri.tryParse(url);
  final host = uri?.host ?? '';
  if (host == 'notes.tutor.invalid') {
    return uri!.path.substring(1).replaceFirst(RegExp(r'-[0-9a-f]{10}$'), '');
  }
  return host.isEmpty ? url : host;
}

/// Whether [url] is a page a browser can show: https, and not one of the
/// `.invalid` addresses that stand for text kept on the PC.
bool isWebPage(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && uri.isScheme('https') && !uri.host.endsWith('.invalid');
}

final RegExp _linkLine = RegExp(r'^\s*https?://\S+\s*$');

/// A subject's goal as the plan shows it: its words, without the lines that
/// only hold a link. The cards link their own source, and on a phone those
/// lines pushed the modules off the screen (gpu-mvs, 2026-12-26). A goal of
/// links alone keeps its web pages.
String goalText(String goal) {
  final lines = goal.split('\n');
  final words = lines.where((line) => !_linkLine.hasMatch(line));
  final text = words.join('\n').trim();
  return text.isNotEmpty
      ? text
      : lines.where((line) => isWebPage(line.trim())).join('\n');
}
