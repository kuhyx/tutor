/// The card rules that code can check; the judge checks the others.
library;

// The patterns are cut at a `|` to fit the line; a space there would be wrong.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'package:python_compat/python_compat.dart';

// A second question joined to the first: "..., and how ...?".
final RegExp _second = pythonRegExp(
  r'\b(?:and|i|oraz|a)\s+(?:(?:na|w|we|do|z|ze|po|od|dla|o|przy|in|on|at|'
  r'by|for|to|with)\s+)?(?:what|how|why|which|where|when|who|whom|whose|'
  r'co|jak|jaki\w*|dlaczego|czym|czemu|czego|gdzie|kiedy|kto|kogo|któr\w+|'
  r'ile|po co)\b',
  ignoreCase: true,
);

// A word that makes a fact unsure.
final RegExp _hedges = pythonRegExp(
  r'\b(?:usually|typically|generally|(?<!how )often|sometimes|commonly|'
  'probably|in most cases|tends? to|zwykle|zazwyczaj|najczęściej|'
  'przeważnie|(?<!jak )często|czasem|czasami|raczej|prawdopodobnie|'
  r'w większości)\b',
  ignoreCase: true,
);

// A card on what an abbreviation stands for.
final RegExp _expansion = pythonRegExp(
  'stands? for|abbreviat|acronym|skrót|skrot|rozwini|rozwija',
  ignoreCase: true,
);

// A card on how something is calculated.
final RegExp _calculate = pythonRegExp(
  r'\b(?:formula|calculate[sd]?|calculating|calculations?|compute[sd]?|'
  r'wz[oó]r\w*|oblicz\w*|wylicz\w*)\b',
  ignoreCase: true,
);

// A list to recall: "which three traits".
final RegExp _list = pythonRegExp(
  r'\b(?:which|what|name|list|jakie|które|wymień)(?:\s+(?:are|were|is|the|'
  'its|their|his|her|these|those|main|key|basic|są|'
  r"\S+['\u2019]s))*\s+(?:two|three|four|five|six|seven|eight|nine|ten|"
  r'dwa|dwie|trzy|cztery|pięć)\b(?!\s+words?\b)(?!-)',
  ignoreCase: true,
);

// The source's own words asked back.
final RegExp _wording = pythonRegExp(
  r'\bin (?:one|two|three|a few) words\b|\bone-line\b|\b(?:what|'
  'which) (?:question|phrase|slogan|words?|line|'
  r'motto)\b[^?]{0,60}?\b(?:say|says|said|recommends?|recommended|'
  r'suggests?|tells?|advises?|uses?|calls?)\b',
  ignoreCase: true,
);

// An equals sign or another sign of mathematics.
final RegExp _maths = pythonRegExp(
  r'[=^\u221a\u2211\u03a3\u00b7\u00d7\u00b2\u00b3\u2044\u00f7\u2264\u2265\u2248]|'
  r'\bsqrt\b|\\frac',
);

/// One rule that a card breaks, and what code saw.
typedef Problem = ({String rule, String why});

/// The rule that only code checks, as the judge never sees `requires`.
const listRule = 'list_recall';

/// Every rule, in the order of the text.
const List<String> ruleIds = [
  'one_question',
  'unguessable',
  'abbreviation',
  'one_term',
  'formula',
  'hedged',
  'mnemonic',
  listRule,
  'exact_wording',
  'plain_front',
  'concrete_cases',
];

/// The rules that the judge checks.
final List<String> judgedRules = [
  for (final rule in ruleIds)
    if (rule != listRule) rule,
];

/// The rules that code sees a card break.
///
/// [hard] is a card that the learner flagged or failed in review. [requires]
/// is null when nobody knows it: then the rule for lists is left out.
List<Problem> cardProblems(
  String front,
  String back, {
  String mnemonic = '',
  bool hard = false,
  List<String>? requires,
}) {
  final joined = _second.firstMatch(front);
  final hedge = _hedges.firstMatch('$front $back');
  final quoted = _wording.firstMatch(front);
  final hasAid = pythonStrip(mnemonic).isNotEmpty;
  return [
    if ('?'.allMatches(front).length > 1)
      (rule: 'one_question', why: 'the front has two question marks')
    else if (joined != null)
      (
        rule: 'one_question',
        why: 'the front joins a second question with "${joined[0]}"',
      ),
    if (hedge != null) (rule: 'hedged', why: 'hedge word "${hedge[0]}"'),
    if (_expansion.hasMatch(front) && !hasAid)
      (rule: 'abbreviation', why: 'an expansion card needs a mnemonic')
    else if (hard && !hasAid)
      (rule: 'mnemonic', why: 'hard for the learner: needs a mnemonic'),
    if (_calculate.hasMatch(front) && !_maths.hasMatch(back))
      (rule: 'formula', why: 'the answer holds no formula'),
    if (quoted != null)
      (
        rule: 'exact_wording',
        why: '"${quoted[0]}" asks for the source\'s words, not the idea',
      ),
    if (requires != null && requires.isEmpty && _list.hasMatch(front))
      (
        rule: listRule,
        why: 'a list card needs one card per item first, in its `requires`',
      ),
  ];
}

/// `rule: why; rule: why`, for a refusal or for the call that repairs a card.
String describeProblems(List<Problem> found) =>
    found.map((one) => '${one.rule}: ${one.why}').join('; ');

/// How many cards break each rule; 0 for a rule that none breaks.
Map<String, int> countProblems(Iterable<List<Problem>> cards) {
  final counts = {for (final rule in ruleIds) rule: 0};
  for (final card in cards) {
    for (final rule in {for (final one in card) one.rule}) {
      counts[rule] = (counts[rule] ?? 0) + 1;
    }
  }
  return counts;
}
