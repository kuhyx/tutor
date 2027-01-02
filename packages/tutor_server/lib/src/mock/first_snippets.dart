/// Programs for the question "what does this print", the first part.
library;

import 'package:tutor_server/src/mock/snippet.dart';

/// Those on the ideas that are asked most.
const firstSnippets = [
  Snippet(
    'mutable default',
    'def add(x, acc=[]):\n'
        '    acc.append(x)\n'
        '    return acc\n'
        '\n'
        'add(1)\n'
        'print(add(2))',
    ['[2]', '[1]', '[2, 1]'],
  ),
  Snippet(
    'slicing',
    "s = 'abcdefg'\n"
        'print(s[1:6:2], s[::-3])',
    ['ace gda', 'bdf geb', 'bdf ged'],
  ),
  Snippet('integer division', 'print(-7 // 2, -7 % 2, 7 // -2)', [
    '-3 -1 -3',
    '-4 1 -3',
    '-3 1 -4',
  ]),
  Snippet('rounding', 'print(round(2.5), round(3.5), round(-0.5))', [
    '3 4 -1',
    '2 4 -1',
    '3 4 0',
  ]),
  Snippet(
    'list aliasing',
    'a = [[0] * 2] * 2\n'
        'a[0][0] = 1\n'
        'print(a)',
    ['[[1, 0], [0, 0]]', '[[0, 0], [1, 0]]', '[[1, 1], [0, 0]]'],
  ),
  Snippet(
    'closures',
    'fs = [lambda: i for i in range(3)]\n'
        'print([f() for f in fs])',
    ['[0, 1, 2]', '[0, 0, 0]', '[1, 1, 1]'],
  ),
  Snippet(
    'sort stability',
    "w = ['bb', 'a', 'cc', 'd']\n"
        'print(sorted(w, key=len, reverse=True))',
    [
      "['cc', 'bb', 'd', 'a']",
      "['a', 'd', 'bb', 'cc']",
      "['bb', 'cc', 'd', 'a']",
    ],
  ),
  Snippet(
    'dict methods',
    "d = {'a': 1}\n"
        "d.setdefault('a', 5)\n"
        "d.setdefault('b', 7)\n"
        'print(d)',
    ["{'a': 5, 'b': 7}", "{'a': 1}", "{'b': 7, 'a': 1}"],
  ),
  Snippet('string methods', "print('a,b,,c'.split(','), 'x  y'.split(' '))", [
    "['a', 'b', 'c'] ['x', 'y']",
    "['a', 'b', '', 'c'] ['x', 'y']",
    "['a', 'b', 'c'] ['x', '', 'y']",
  ]),
  Snippet(
    'generators',
    'g = (x * x for x in range(4))\n'
        'next(g)\n'
        'print(sum(g), sum(g))',
    ['14 14', '13 0', '15 0'],
  ),
  Snippet('boolean logic', "print(0 or 'x', '' and 5, None or 0 or [])", [
    'x 5 []',
    '0  0',
    'x  0',
  ]),
  Snippet(
    'set operations',
    'print(sorted({1, 2, 3} ^ {2, 3, 4}), len({1, 2} | {2, 3}))',
    ['[1, 4] 4', '[2, 3] 3', '[1, 2, 3, 4] 3'],
  ),
  Snippet(
    'tuple unpacking',
    'a, *b, c = range(5)\n'
        'print(a, b, c)',
    ['0 [1, 2, 3] 3', '0 [1, 2, 3, 4] 4', '0 (1, 2, 3) 4'],
  ),
  Snippet(
    'f-string format',
    'n = 1234.5678\n'
        "print(f'{n:,.1f}|{n:>10.2f}|{7:03d}')",
    ['1,234.6|   1234.57|7', '1234.6|1234.57|007', '1,234.5|  1234.57|007'],
  ),
  Snippet(
    'scope',
    'x = 1\n'
        'def f():\n'
        '    x = 2\n'
        '    def g():\n'
        '        nonlocal x\n'
        '        x += 1\n'
        '    g()\n'
        '    return x\n'
        '\n'
        'print(f(), x)',
    ['2 1', '3 3', '2 2'],
  ),
  Snippet(
    'comprehension',
    "print({k: v for k, v in zip('abc', [1, 2])}, [i for i in range(10) if i "
        '% 3 == 0][-1])',
    [
      "{'a': 1, 'b': 2, 'c': None} 9",
      "{'a': 1, 'b': 2} 6",
      "{'a': 1, 'b': 2, 'c': 3} 9",
    ],
  ),
  Snippet(
    'mutable alias',
    'a = [1, 2]\n'
        'b = a\n'
        'b.append(3)\n'
        'print(a, a is b)',
    ['[1, 2] True', '[1, 2, 3] False', '[1, 2] False'],
  ),
  Snippet(
    'mutable arg',
    'def f(xs):\n'
        '    xs += [9]\n'
        '    xs = xs + [8]\n'
        '    return xs\n'
        '\n'
        'v = [1]\n'
        'print(f(v), v)',
    ['[1, 9, 8] [1]', '[1, 8] [1, 9]', '[1, 9] [1, 9, 8]'],
  ),
  Snippet(
    'tuple of list',
    't = ([1], 2)\n'
        't[0].append(5)\n'
        'print(t)',
    ['([1], 2)', 'TypeError', '([5], 2)'],
  ),
  Snippet(
    'default arg',
    'def f(n, seen=set()):\n'
        '    seen.add(n)\n'
        '    return len(seen)\n'
        '\n'
        'f(1)\n'
        'f(2)\n'
        'print(f(2))',
    ['1', '3', '2 2'],
  ),
  Snippet(
    'default arg none',
    'def f(n, acc=None):\n'
        '    acc = acc or []\n'
        '    acc.append(n)\n'
        '    return acc\n'
        '\n'
        'f(1)\n'
        'print(f(2), f(3, [7]))',
    ['[1, 2] [7, 3]', '[2] [3]', '[1, 2] [3]'],
  ),
  Snippet(
    'default evaluated once',
    'x = 1\n'
        'def f(a=x):\n'
        '    return a\n'
        '\n'
        'x = 2\n'
        'print(f(), f(5))',
    ['2 5', '1 1', '2 2'],
  ),
  Snippet(
    'late binding',
    'fs = []\n'
        'for i in range(3):\n'
        '    fs.append(lambda: i * 10)\n'
        'print([f() for f in fs])',
    ['[0, 10, 20]', '[10, 10, 10]', '[0, 0, 0]'],
  ),
  Snippet(
    'bound closure',
    'fs = [lambda i=i: i * 10 for i in range(3)]\n'
        'print([f() for f in fs])',
    ['[20, 20, 20]', '[0, 10, 20, 30]', '[10, 20, 30]'],
  ),
  Snippet(
    'global scope',
    'n = 5\n'
        'def f():\n'
        '    global n\n'
        '    n += 1\n'
        '    return n\n'
        '\n'
        'print(f(), n)',
    ['6 5', '5 5', '5 6'],
  ),
  Snippet(
    'scope shadow',
    "x = 'g'\n"
        'def f():\n'
        '    print(x)\n'
        "    x = 'l'\n"
        '\n'
        'try:\n'
        '    f()\n'
        'except UnboundLocalError:\n'
        "    print('unbound')",
    ['g', 'l', 'g unbound'],
  ),
  Snippet(
    'copy vs deepcopy',
    'import copy\n'
        'a = [[1], [2]]\n'
        'b = copy.copy(a)\n'
        'c = copy.deepcopy(a)\n'
        'a[0].append(9)\n'
        'print(b[0], c[0])',
    ['[1] [1]', '[1, 9] [1, 9]', '[1] [1, 9]'],
  ),
  Snippet(
    'shallow copy',
    'a = [1, [2, 3]]\n'
        'b = a[:]\n'
        'b[0] = 99\n'
        'b[1][0] = 77\n'
        'print(a)',
    ['[99, [77, 3]]', '[1, [2, 3]]', '[99, [2, 3]]'],
  ),
  Snippet(
    'dict copy',
    "d = {'k': [1]}\n"
        'e = dict(d)\n'
        "e['k'].append(2)\n"
        "e['z'] = 0\n"
        'print(d)',
    ["{'k': [1, 2], 'z': 0}", "{'k': [1]}", "{'k': [1], 'z': 0}"],
  ),
  Snippet(
    'generator exhausted',
    'g = (n for n in [1, 2, 3])\n'
        'print(list(g), list(g))',
    ['[1, 2, 3] [1, 2, 3]', '[1, 2, 3] [1]', '[] []'],
  ),
  Snippet(
    'generator function',
    'def gen():\n'
        '    yield 1\n'
        '    return 5\n'
        '    yield 2\n'
        '\n'
        'print(list(gen()))',
    ['[1, 5]', '[1, 2]', '[5]'],
  ),
  Snippet(
    'lazy generator',
    'def g():\n'
        "    print('a')\n"
        '    yield 1\n'
        '\n'
        'x = g()\n'
        "print('b')\n"
        'next(x)',
    ['a\nb', 'b', 'a'],
  ),
  Snippet(
    'next with default',
    'it = iter([10])\n'
        "print(next(it), next(it, 'end'), next(it, 'end'))",
    ['10 10 end', '10 None None', 'StopIteration'],
  ),
  Snippet('floor div negatives', 'print(-9 // 4, -9 % 4, 9 // -4, 9 % -4)', [
    '-2 -1 -2 1',
    '-2 1 -2 -1',
    '-2 3 -2 -3',
  ]),
  Snippet('divmod', 'print(divmod(-7, 3), divmod(7, -3), divmod(7.5, 2))', [
    '(-2, -1) (-2, 1) (3.0, 1.5)',
    '(-3, 2) (-2, 1) (3.0, 1.5)',
    '(-3, 2) (-3, -2) (3, 1.5)',
  ]),
  Snippet('true division', 'print(7 / 2, 8 / 2, 7 // 2.0, 2 ** -1)', [
    '3.5 4 3.0 0.5',
    '3 4.0 3 0',
    '3.5 4.0 3 0.5',
  ]),
  Snippet(
    'bankers rounding',
    'print(round(0.5), round(1.5), round(2.5), round(-1.5))',
    ['1 2 3 -2', '1 2 3 -1', '0 2 3 -2'],
  ),
  Snippet(
    'round digits',
    'print(round(2.675, 2), round(1234, -2), round(0.125, 2))',
    ['2.68 1200 0.13', '2.68 1230 0.12', '2.67 1200 0.13'],
  ),
  Snippet(
    'float equality',
    'print(0.1 + 0.2 == 0.3, abs(0.1 + 0.2 - 0.3) < 1e-9)',
    ['True True', 'False False', 'True False'],
  ),
  Snippet(
    'dict order',
    'd = {}\n'
        "d['b'] = 1\n"
        "d['a'] = 2\n"
        "d['b'] = 3\n"
        'print(list(d.items()))',
    ["[('a', 2), ('b', 3)]", "[('b', 1), ('a', 2)]", "[('a', 2), ('b', 1)]"],
  ),
];
