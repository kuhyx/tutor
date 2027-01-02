/// The palindrome task of a mock.
///
/// What is right comes from the functions here, never from a model. The
/// learner sees and runs the first examples; the hidden ones count at the end.
library;

import 'package:code_runner/code_runner.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/solution_run.dart' show RunCode;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// A text of this length is not shown.
const _long = 400;

/// The longest palindrome in [text], the leftmost one of several.
String longestPalindrome(String text) {
  var best = '';
  for (var centre = 0; centre < 2 * text.length - 1; centre++) {
    var (low, high) = (centre ~/ 2, centre ~/ 2 + centre % 2);
    while (low >= 0 && high < text.length && text[low] == text[high]) {
      low--;
      high++;
    }
    if (high - low - 1 > best.length) best = text.substring(low + 1, high);
  }
  return best;
}

/// How many characters of [text], in their order, can make a palindrome.
int longestPalindromeWithGaps(String text) {
  final size = text.length;
  if (size == 0) return 0;
  final most = [for (var at = 0; at < size; at++) List.filled(size, 0)];
  for (var from = size - 1; from >= 0; from--) {
    most[from][from] = 1;
    for (var to = from + 1; to < size; to++) {
      final (inner, left, right) = (
        most[from + 1][to - 1],
        most[from][to - 1],
        most[from + 1][to],
      );
      most[from][to] = text[from] == text[to]
          ? inner + 2
          : left > right
          ? left
          : right;
    }
  }
  return most[0][size - 1];
}

/// One form of the task.
enum PalindromeTask {
  /// The palindrome itself.
  substring(
    'substr',
    slug: 'longest-palindromic-substring',
    title: 'Longest palindromic substring',
    statement:
        'Return the longest palindromic **substring** of `s` (contiguous). If '
        'several have the maximum length return the leftmost one. '
        '`1 <= len(s) <= 1000`.',
    starter: 'def longest_palindrome(s: str) -> str:\n    ',
    solve: longestPalindrome,
    visible: ['babad', 'cbbd', 'a'],
    longest:
        'ccaaacbbbbbccbaabcacbcbacaccacabbbccaaccbcbacaaacbaacacaccccaabacccb'
        'abccbabcaabbacabacbbaccbbacbaaaccbacaaaabcaacaabaabccaccccacccaaacab'
        'bacaacaccbcaaacaabbabacaccccbaaccabaccbbbababaacacbbbbbcbbacbccacccb'
        'caaabacbbabbcbbcaccbbccccaaaabcaaccaacbbabbcbabaaaaacacbbcbcacaaacba'
        'bcacbcbbccbabbabbacbaabaabcabcaccccabbcbcbcacbcabcacaabbbabbaaaacbaa'
        'aacaabccabbbccbacacccacacaacaabbaaabcaacbbbbbcbbccbbbbaabbab',
  ),

  /// Its length when characters may be left out.
  subsequence(
    'subseq',
    slug: 'longest-palindromic-subsequence',
    title: 'Longest palindromic subsequence',
    statement:
        'Return the **length** of the longest palindromic **subsequence** of '
        '`s` (characters in order, not necessarily contiguous). '
        '`1 <= len(s) <= 1000`.',
    starter: 'def longest_palindrome_subseq(s: str) -> int:\n    ',
    solve: longestPalindromeWithGaps,
    visible: ['bbbab', 'cbbd', 'a'],
    longest:
        'bbbabcaaaaacbaabcbcacbcacccaaabaacbaaacabcacbccabcacbbaabacabbaacabc'
        'bbcbaaacababccaacbcbbcbaaccacbbbbacbaabcbbaaaacaaaaaaaccbbcbbcabbbac'
        'ccaabcacabcaabccbbccbabaaaabcbaccaaacbcbbacabcaccaccccabacbcbbccbcbc'
        'aaacaaccbbcaacabacacccbbcabbcbabccbacaaabacaacaaaaaaaacccbcbcaababca'
        'baccccbbbaabaacccaabbbbabcbbccabbcabbaccccaaabaabaacacabaaabacbbcaac'
        'cacccbaacabbcbaaabccbcabbabacacccacbcbaaacbcabcbacbbaaacbccc',
  ),

  /// The length of the first one.
  substringLength(
    'substr_len',
    slug: 'longest-palindromic-substring',
    title: 'Longest palindromic substring: length',
    statement:
        'Return the **length** of the longest palindromic **substring** of '
        '`s` (contiguous). `1 <= len(s) <= 1000`.',
    starter: 'def palindrome_length(s: str) -> int:\n    ',
    solve: _lengthOfLongest,
    visible: ['babad', 'cbbd', 'a'],
    longest:
        'caacbabacacbbaccabbabcaaccabbccbbbbbbcacbcaaababaacacbacccbccaababaa'
        'bbbababbaccbcbbbbaacccccacacbabcaaaccaabbacbabbcbabcaabccacaaccaacab'
        'aabbcccbcbcabbbbbcabbcacccbbccaaaaacbcbbacabbbacabbacacabacbbaabbcab'
        'cbbbaaaabacccaaabccbbbababaccabbbbbaccaabbccacbcccbaccbacacaabacbaca'
        'cacacbabbabaccbabccabaaaccbccccbcbcbbbbcbbcbacbaaacacbaaabaaaccbaacc'
        'bbacbacbacaaccbbcaacababcacaccabbababcacabbcbbababacabcacbac',
  );

  new(
    this.word, {
    required this.slug,
    required this.title,
    required this.statement,
    required this.starter,
    required this.solve,
    required this.visible,
    required this.longest,
  });

  /// The one that a paper stored as [word].
  factory of(String word) => values.firstWhere((one) => one.word == word);

  /// Its name in a stored paper.
  final String word;

  /// The problem of LeetCode.
  final String slug;

  /// Its name in the app.
  final String title;

  /// What to write.
  final String statement;

  /// How the answer begins.
  final String starter;

  /// The right answer.
  final Object Function(String text) solve;

  /// The examples that the learner sees.
  final List<String> visible;

  /// The last hidden example, which a slow solution does not pass.
  final String longest;

  /// The task as the app shows it.
  Json get shown => {
    'id': 'pc1',
    'section': 'py_code',
    'title': title,
    'topic': 'palindrome',
    'prompt_md': statement,
    'starter': starter,
  };

  /// How [code] does on each example, also on the hidden ones if [isGraded].
  Future<List<Json>> run(
    String code,
    RunCode runCode, {
    required bool isGraded,
  }) async {
    final texts = [
      ...visible,
      if (isGraded) ...[..._hidden, longest],
    ];
    return [
      for (final got in await runCode('python3', code, starter, [
        for (final (at, text) in texts.indexed)
          Example(at + 1, {'s': text}, solve(text)),
      ]))
        {
          'n': got.example.n,
          'ok': got.ok,
          'input': _short(got.example.args['s']),
          'expected': _short(got.example.expected),
          'actual': _short(got.actual),
          'error': got.error,
        },
    ];
  }
}

const _hidden = [
  'a', 'ac', 'aaaa', 'abcd', 'forgeeksskeegfor', 'abacdfgdcaba', //
  'racecarxyz', 'xyzracecar', 'bananas', 'agbdba', 'cbbdcbbdcbbd',
];

int _lengthOfLongest(String text) => longestPalindrome(text).length;

Object? _short(Object? value) =>
    lengthOf(pythonStrOf(value)) < _long ? value : '(long)';
