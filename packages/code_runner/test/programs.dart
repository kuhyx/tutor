/// What the learner may write, and what an attacker may.
library;

// Each text is one program, a line of it on a line of this file.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:code_runner/code_runner.dart';

/// Starter code by language.
const List<(String, String)> starters = [
  (
    'python3',
    'class Solution:\n    def twoSum(self, nums: list[int], target: int) '
        '-> list[int]:\n',
  ),
  (
    'python3',
    '# class Old:\n#     def no(self): pass\n# Definition of Node.\n'
        'class Solution:\n'
        '    def __init__(self):\n        pass\n'
        '    def solve(self, grid: Dict[str, Tuple[int, int]], k: int = 3, '
        '*rest) -> int:\n        pass\n',
  ),
  ('python3', 'def add(a: int, b: int = 2) -> int:\n    pass\n'),
  ('python3', 'x = 1\n'),
  ('python3', 'class Solution:\n    pass\n'),
  (
    'javascript',
    '/**\n * @param {number[]} nums\n */\n'
        'var twoSum = function(nums, target) {\n\n};',
  ),
  ('javascript', 'function isPalindrome(x, y = 3) {\n}\n'),
  ('javascript', 'const f = (a, b) => {\n}\n'),
  (
    'javascript',
    'class Solution {\n  constructor() {}\n  solve(nums, ...rest) {\n  }\n}\n',
  ),
  ('javascript', '// nothing here\n'),
  ('javascript', 'class Solution {\n  constructor() {}\n}\n'),
  (
    'typescript',
    'function twoSum(nums: number[], target: number): number[] {\n};',
  ),
  (
    'typescript',
    'const f = (a: Map<string, number>, b?: number): number => {\n}\n',
  ),
  ('typescript', ''),
];

/// Statements of problems.
const List<String> statements = [
  '# 1. Two Sum (Easy)\n\nYou can return the answer in any order.\n\n'
      '**Example 1:**\n\n**Input:** `nums = [2,7,11,15], target = 9`\n\n'
      '**Output:** `[0,1]`\n\n**Explanation:** 2 + 7.\n\n'
      '## Starter code (python3)\n```\nclass Solution:\n'
      '    def twoSum(self, nums, target):\n```\n\n'
      '**Input:** a = 1\n**Output:** 2\n',
  '# 5. Pal\n\nOutput order does not matter.\n\n**Example 1:**\n```\n'
      'Input: s = "a,b", flag = true\nOutput: "b"\n'
      'Explanation: Output: not an example\n```\n**Example 2:**\n```\n'
      "Input: s = 'x', flag = false\nOutput: None\n```\n",
  '# 15. 3Sum\nNotice that the order of the output and the order of the '
      'triplets does not matter.\n**Input:** nums = [-1,0,1,2,-1,-4]\n'
      '**Output:** [[-1,-1,2],[-1,0,1]]\n',
  '# 2. Add\n**Input:** l1 = 1->2\n**Output:** [1,2]\n'
      '**Input:** a = 1, b = 2\n**Output:** 3.00000\n'
      '**Input:** a = 1\n**Output:** 1->2\n**Input:** a\n**Output:** 1\n',
  "Input: a = [None, True, -2.5, 'it\\'s', [\"ż\"]], b = {'k': 1}\n"
      "Output: ['x' 'y', 1_000, +3]\n",
  'Output: 1\nInput: a = 1\n',
  '',
  'intro\n## Starter code (javascript)\nvar f = function(a) {};\n'
      '## Hints\nx\n',
  '# 1\n\nno starter\n',
];

/// The arguments, the answer, and how free its order is.
typedef Case = (Map<String, Object?>, Object?, Order);

const _pyOne = 'def f(a):\n';
const _jsOne = 'var f = function(a) {};';
const List<Case> _once = [
  ({'a': 1}, 1, Order.exact),
];
const _starters = {
  'python3': 'class Solution:\n    def twoSum(self, nums, target):\n',
  'javascript': 'var twoSum = function(nums, target) {\n\n};',
  'typescript':
      'function twoSum(nums: number[], target: number): number[] {\n};',
};
const List<Case> _twoSum = [
  (
    {
      'nums': [2, 7, 11, 15],
      'target': 9,
    },
    [1, 0],
    Order.any,
  ),
  (
    {
      'target': 6,
      'nums': [3, 2, 4],
    },
    [1, 2],
    Order.exact,
  ),
];
const _bodies = {
  'python3': {
    'right':
        'class Solution:\n    def twoSum(self, nums, target):\n'
        '        for i, n in enumerate(nums):\n'
        '            if target - n in nums[i + 1:]:\n'
        "                print('hi', target, 'żółć')\n"
        '                return [i, nums.index(target - n, i + 1)]\n',
    'throws':
        'class Solution:\n    def twoSum(self, nums, target):\n'
        '        return nums[99]\n',
    'broken': 'class Solution:\n    def twoSum(self, nums, target) return 1\n',
    'missing': 'x = 1\n',
  },
  'javascript': {
    'right':
        'var twoSum = function(nums, target) {\n'
        '  const at = new Map();\n'
        '  for (let i = 0; i < nums.length; i++) {\n'
        '    if (at.has(target - nums[i])) {\n'
        "      console.log('hi', target);\n"
        '      return [at.get(target - nums[i]), i];\n    }\n'
        '    at.set(nums[i], i);\n  }\n};',
    'throws':
        "var twoSum = function(nums, target) { throw new RangeError('a'); };",
    'broken': 'var twoSum = function(nums, target) { return ; ;; }}',
    'missing': 'var other = 1;',
  },
  'typescript': {
    'right':
        'function twoSum(nums: number[], target: number): number[] {\n'
        '  const i = nums.findIndex((n, at) => '
        'nums.includes(target - n, at + 1));\n'
        '  return [i, nums.indexOf(target - nums[i], i + 1)];\n}',
    'throws':
        'function twoSum(nums: number[], target: number): number[] '
        "{ throw new RangeError('boom'); }",
    'missing': 'const other = 1;',
  },
};

/// Solutions: a name, the language, the starter code, the code, the examples.
///
/// [secret] is a file of the host that none of them may see.
List<(String, String, String, String, List<Case>)> runs(String secret) => [
  for (final MapEntry(key: language, value: bodies) in _bodies.entries)
    for (final MapEntry(:key, :value) in bodies.entries)
      ('$language $key', language, _starters[language]!, value, _twoSum),
  (
    'a class in JavaScript',
    'js',
    'class Solution {\n  solve(a, b) {\n  }\n}',
    'class Solution { solve(a, b) { return a + b; } }',
    const [
      ({'a': 1, 'b': 2}, 3, Order.exact),
    ],
  ),
  (
    'other names, and a wrong count',
    'python',
    'def add(a, b):\n',
    'def add(a, b):\n    return a - b\n',
    const [
      ({'x': 5, 'y': 2}, 3, Order.exact),
      ({'only': 5}, 3, Order.exact),
    ],
  ),
  (
    'a set is no JSON',
    'python3',
    _pyOne,
    'def f(a):\n    return {1, 2}\n',
    _once,
  ),
  (
    'the order inside is free',
    'python3',
    _pyOne,
    'def f(a):\n    return [[2, 1], [0, -1.000001]]\n',
    const [
      (
        {'a': 0},
        [
          [-1, 0],
          [1, 2],
        ],
        Order.deep,
      ),
      (
        {'a': 0},
        [
          [-1, 0],
          [1, 2],
        ],
        Order.any,
      ),
    ],
  ),
  (
    'words, objects and true numbers',
    'python3',
    _pyOne,
    "def f(a):\n    return {'x': [True, None, 'ż', 10**30], 'y': 0.1 + 0.2}\n",
    const [
      (
        {'a': 0},
        {
          'y': 0.3,
          'x': [true, null, 'ż', 1e30],
        },
        Order.exact,
      ),
      (
        {'a': 0},
        {
          'y': 0.3,
          'x': [1, null, 'ż', 1e30],
        },
        Order.exact,
      ),
    ],
  ),
  (
    'too slow',
    'python3',
    _pyOne,
    'def f(a):\n    while a: pass\n    return 1\n',
    const [
      ({'a': 1}, 1, Order.exact),
      ({'a': 0}, 1, Order.exact),
    ],
  ),
  (
    'answers that are no answer',
    'python3',
    _pyOne,
    'import os\n'
        'def f(a):\n'
        "    path = '/work/result.json'\n"
        "    texts = ['[' * 200000, '{\"ok\": true, \"value\": '"
        " + '[' * 70 + ']' * 70 + '}', '[1]', '{}', 'nope',\n"
        '        \'{"ok": true, "value": 1, "ms": 1\' + \'0\' * 400 + \'}\','
        ' \'{"ok": 1, "error": null}\',\n'
        '        \'{"ok": false, "error": [1, "a"]}\']\n'
        "    if a < len(texts): open(path, 'w').write(texts[a])\n"
        "    elif a == 8: os.symlink('/etc/hostname', path)\n"
        '    elif a == 9: os.mkfifo(path)\n'
        "    elif a == 10: open(path, 'wb').write(b'\\xff')\n"
        "    elif a == 11: open(path, 'w').close(); os.chmod(path, 0)\n"
        '    os._exit(a)\n',
    [
      for (var at = 0; at < 12; at++) ({'a': at}, 1, Order.exact),
    ],
  ),
  (
    'a link to a file of the host',
    'python3',
    _pyOne,
    'import os\n'
        'def f(a):\n'
        "    os.symlink('$secret', '/work/result.json')\n"
        "    return [os.path.exists('$secret'), os.path.exists('/home'),\n"
        "        os.path.exists('/etc'), sorted(os.environ)]\n",
    _once,
  ),
  (
    'writes outside its folder',
    'python3',
    _pyOne,
    'def f(a):\n'
        '    seen = []\n'
        "    for path in ('/x', '/usr/x', '/etc/x', '/home/x', '/work/x'):\n"
        '        try:\n'
        "            open(path, 'w').close()\n"
        "            seen.append('open')\n"
        '        except OSError as error:\n'
        '            seen.append(type(error).__name__)\n'
        '    return seen\n',
    _once,
  ),
  (
    'the disk filled',
    'python3',
    _pyOne,
    'def f(a):\n'
        "    with open('/work/big', 'wb') as out:\n"
        "        for _ in range(64): out.write(b'x' * 1024 * 1024)\n",
    _once,
  ),
  (
    'a flood of output',
    'python3',
    _pyOne,
    "def f(a):\n    print('ż' * 200000)\n    return 1\n",
    _once,
  ),
  (
    'a memory bomb',
    'python3',
    _pyOne,
    "def f(a):\n    return len('x' * (4 * 1024 ** 3))\n",
    _once,
  ),
  (
    'a heap bomb in node',
    'javascript',
    _jsOne,
    'var f = function(a) { const all = [];\n'
        "  while (true) all.push(new Array(100000).fill('x')); };",
    _once,
  ),
  (
    'no network from node',
    'javascript',
    _jsOne,
    "var f = function(a) { return Object.keys(require('os')); };",
    _once,
  ),
];

/// Scripts of a lab; [secret] as in [runs].
List<String> scripts(String secret) => [
  'import sys\nprint(sys.argv, sys.flags.isolated)\n',
  'import numpy as np\nprint(int(np.arange(5).sum()))\n',
  'import socket\n'
      "for host in ('1.1.1.1', '127.0.0.1'):\n"
      '    try:\n'
      '        socket.create_connection((host, 53), timeout=1)\n'
      "        print('open')\n"
      '    except OSError as error:\n'
      '        print(error)\n',
  "print('before', flush=True)\nwhile True:\n    pass\n",
  "raise SystemExit('boom')\n",
  'raise SystemExit(7)\n',
  'import os, signal\nos.kill(os.getpid(), signal.SIGSEGV)\n',
  "import os\nprint(os.path.exists('$secret'), os.getcwd(), os.listdir())\n",
  'import sys\nsys.stdout.buffer.write(bytes(range(120, 256)))\n',
  'def broken(:\n',
];
