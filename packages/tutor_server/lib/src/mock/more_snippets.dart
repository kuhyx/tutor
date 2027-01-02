/// Programs for the question "what does this print", the second part.
library;

import 'package:tutor_server/src/mock/snippet.dart';

/// More of them.
const moreSnippets = [
  Snippet(
    'dict pop order',
    "d = {'x': 1, 'y': 2}\n"
        "d.pop('x')\n"
        "d['x'] = 3\n"
        'print(list(d))',
    ["['x', 'y']", "['y']", "['x']"],
  ),
  Snippet(
    'dict get',
    "d = {'a': 0}\n"
        "print(d.get('a', 5), d.get('b', 5), d.get('b'))",
    ['5 5 None', '0 5 0', '0 None None'],
  ),
  Snippet(
    'string slicing',
    "s = 'abcdef'\n"
        'print(s[2:], s[:-2], s[-3:-1], s[::2])',
    ['cdef abcde de ace', 'cdef abcd ef ace', 'cdef abcd de bdf'],
  ),
  Snippet(
    'slice out of range',
    "s = 'abc'\n"
        'print(s[1:100], repr(s[5:]), repr(s[-10:2]))',
    ["bc IndexError 'ab'", "bc None 'ab'", "bc '' 'abc'"],
  ),
  Snippet(
    'string immutable',
    "s = 'hello'\n"
        't = s.upper()\n'
        "print(s, t, s.replace('l', 'L', 1))",
    ['HELLO HELLO heLlo', 'hello HELLO heLLo', 'hello HELLO HELLO'],
  ),
  Snippet(
    'is vs ==',
    'a = [1]\n'
        'b = [1]\n'
        'c = a\n'
        'print(a == b, a is b, a is c)',
    ['True True True', 'False False True', 'True False False'],
  ),
  Snippet(
    'is none',
    'x = []\n'
        'print(x == None, x is None, not x)',
    ['True False True', 'False True False', 'False False False'],
  ),
  Snippet(
    'try finally return',
    'def f():\n'
        '    try:\n'
        "        return 'try'\n"
        '    finally:\n'
        "        print('fin')\n"
        '\n'
        'print(f())',
    ['try', 'fin', 'try\nfin'],
  ),
  Snippet(
    'finally overrides',
    'def f():\n'
        '    try:\n'
        '        return 1\n'
        '    finally:\n'
        '        return 2\n'
        '\n'
        'print(f())',
    ['1', 'None', '1 2'],
  ),
  Snippet(
    'except order',
    'try:\n'
        "    {}['k']\n"
        'except LookupError:\n'
        "    print('lookup')\n"
        'except KeyError:\n'
        "    print('key')\n"
        'else:\n'
        "    print('else')\n"
        'finally:\n'
        "    print('done')",
    ['key\ndone', 'lookup', 'lookup\nelse\ndone'],
  ),
  Snippet(
    'try else',
    'try:\n'
        "    x = int('7')\n"
        'except ValueError:\n'
        "    print('bad')\n"
        'else:\n'
        "    print('ok', x)\n"
        'finally:\n'
        "    print('end')",
    ['ok 7', 'bad\nend', 'ok 7\nend\nbad'],
  ),
  Snippet(
    'sort in place',
    'xs = [3, 1, 2]\n'
        'r = xs.sort()\n'
        'print(r, xs, sorted(xs, reverse=True))',
    [
      '[1, 2, 3] [1, 2, 3] [3, 2, 1]',
      'None [3, 1, 2] [3, 2, 1]',
      'None [1, 2, 3] [1, 2, 3]',
    ],
  ),
  Snippet(
    'list multiply',
    'a = [0] * 3\n'
        'a[1] = 5\n'
        'b = [[0]] * 2\n'
        'b[0].append(1)\n'
        'print(a, b)',
    [
      '[0, 5, 0] [[0, 1], [0]]',
      '[5, 5, 5] [[0, 1], [0, 1]]',
      '[0, 5, 0] [[0], [0]]',
    ],
  ),
  Snippet(
    'list slice assign',
    'xs = [1, 2, 3, 4]\n'
        'xs[1:3] = [9]\n'
        'print(xs, xs[::-1])',
    [
      '[1, 9, 3, 4] [4, 3, 9, 1]',
      '[1, 9, 9, 4] [4, 9, 9, 1]',
      '[1, 9, 4] [1, 9, 4]',
    ],
  ),
  Snippet(
    'star args',
    'def f(*a, **k):\n'
        '    return len(a), sorted(k)\n'
        '\n'
        'print(f(1, 2, x=3, y=4), f())',
    [
      '(4, []) (0, [])',
      "(2, {'x', 'y'}) (0, set())",
      "(2, ['x', 'y']) (0, None)",
    ],
  ),
  Snippet(
    'tuple augmented',
    't = (1, 2)\n'
        'u = t\n'
        't += (3,)\n'
        'print(t, u)',
    ['(1, 2, 3) (1, 2, 3)', '(1, 2) (1, 2)', '(1, 2) (1, 2, 3)'],
  ),
  Snippet(
    'comprehension scope',
    "x = 'out'\n"
        'r = [x for x in range(3)]\n'
        'print(x, r)',
    ['2 [0, 1, 2]', 'out [1, 2, 3]', '2 [1, 2, 3]'],
  ),
  Snippet(
    'truthiness',
    "print(bool([]), bool([0]), bool(''), bool(' '), bool(0.0))",
    [
      'False False False True False',
      'True True False True False',
      'False True False False False',
    ],
  ),
  Snippet('chained compare', 'print(1 < 2 < 3, 3 > 2 > 2, 1 == 1 != 2)', [
    'True True True',
    'False False True',
    'True False False',
  ]),
  Snippet(
    'string multiply',
    "print('ab' * 2 + 'c' * 0, 'x'.join(['1', '2', '3']), 'a-b'.split('-', "
        '1))',
    ["ab 1x2x3 ['a', 'b']", "abab x1x2x3 ['a-b']", "abab 1x2x3 ['a-b']"],
  ),
  Snippet(
    'set order free',
    's = {3, 1, 2, 3}\n'
        'print(sorted(s), len(s), 2 in s)',
    ['[1, 2, 3, 3] 4 True', '[1, 2, 3] 3 False', '[1, 2, 3] 4 True'],
  ),
  Snippet(
    'int string',
    "print('3' + '4', int('3') + int('4'), '3' * 3, int('1_0'))",
    ['7 7 9 10', '34 7 9 10', '34 7 333 ValueError'],
  ),
  Snippet(
    'while else',
    'n = 0\n'
        'while n < 3:\n'
        '    n += 1\n'
        '    if n == 5:\n'
        '        break\n'
        'else:\n'
        "    print('else', n)",
    ['3', 'else 5', 'else 4'],
  ),
  Snippet(
    'enumerate zip',
    "print(list(enumerate('ab', 1)), list(zip('abc', [1, 2])))",
    [
      "[(0, 'a'), (1, 'b')] [('a', 1), ('b', 2)]",
      "[(1, 'a'), (2, 'b')] [('a', 1), ('b', 2), ('c', None)]",
      "[(1, 'a'), (2, 'b')] [('a', 1), ('b', 2), ('c', 3)]",
    ],
  ),
];
