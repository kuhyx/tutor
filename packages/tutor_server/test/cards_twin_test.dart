/// The card maker asks the models the same and writes the same files as in
/// Python. The answers of the models are those that Python got.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/card_maker.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/lessons.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/signed_doc.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_problems.dart';
import 'package:tutor_server/src/wiki.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

class _Problems extends UnitProblems {
  new() : super(curriculum: File(''), pool: File(''), warn: printOnFailure);

  @override
  List<Json> of(String subject, String module) => [
    {
      'slug': 'two-sum',
      'title': 'Two Sum',
      'tags': ['array', 'map'],
    },
    {'slug': 'top-k', 'title': 'Top K', 'tags': null},
  ];
}

const _line =
    'A heap keeps its largest key at the root of the tree for quick reads. ';
final String _text =
    '$_line${'Żółw number one walks along the tree of keys every day. ' * 200}';

Future<List<int>> _fetch(String url) async {
  final query = Uri.parse(url).queryParameters;
  return utf8.encode(
    jsonEncode({
      'query': query['list'] == 'search'
          ? {
              'search': [
                {'title': 'Heap tree'},
                {'title': 'Derby car rules'},
              ],
            }
          : {
              'pages': [
                {'title': query['titles'], 'extract': _text},
              ],
            },
    }),
  );
}

Future<Page> _get(String url) async {
  if (url.contains('dead')) throw const FetchError('gone');
  final text = url.contains('short') ? 'short' : 'Notes\n$_text';
  return (body: utf8.encode(text), type: 'text/plain');
}

/// Where [question] leaves the one of [known] that is the most like it.
String _nearest(String question, Iterable<String> known) {
  var (most, best) = (-1, '');
  for (final other in known) {
    var same = 0;
    while (same < question.length &&
        same < other.length &&
        question[same] == other[same]) {
      same++;
    }
    if (same > most) (most, best) = (same, other);
  }
  String part(String text) => text.substring(
    (most - 150).clamp(0, text.length),
    (most + 250).clamp(0, text.length),
  );
  return 'Python never asked:\n${part(question)}\nbut:\n${part(best)}';
}

void main() {
  test('the card maker is the same as in Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_cards');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final (python, dart) = (
      Directory('${home.path}/python')..createSync(),
      Directory('${home.path}/dart'),
    );
    final twin =
        (await askPython('cards_twin.py', {
              'root': python.path,
              'copy': dart.path,
              'key': key.path,
            }))!
            as Json;
    final answers = <String, List<Object?>>{
      for (final call
          in (twin['calls']! as List<Object?>).cast<List<Object?>>())
        jsonEncode(call.sublist(0, 3)): call,
    };
    final asked = <String>{};
    Future<Json> model(String rules, String prompt, Json form) async {
      final question = jsonEncode([rules, prompt, form]);
      asked.add(question);
      final call = answers[question];
      if (call == null) fail(_nearest(question, answers.keys));
      if (call[4] case final String why) {
        throw RequestError(RequestCode.modelError, why);
      }
      return jsonDecode(jsonEncode(call[3])) as Json;
    }

    final sources = Sources(
      Directory('${home.path}/sources'),
      warn: printOnFailure,
      get: _get,
    );
    final maker = CardMaker(
      all: Curriculum(
        state: LearnedState(dart, keyFile: key, warn: printOnFailure),
        clock: () => 1700000000000,
        models: modelsOf(model),
        wiki: Wiki(Directory('${home.path}/wiki'), sources, fetch: _fetch),
        phase: TheoryPhase(file: File(''), keyFile: key, warn: printOnFailure),
        device: 'pc',
      ),
      lean: LeanCheck.ofUser(warn: printOnFailure),
      lessons: Lessons(
        Directory('${dart.path}/postmortems'),
        SignedDocs(keyFile: key, warn: printOnFailure),
      ),
      problems: _Problems(),
    );
    final out = twin['out']! as Json;
    final made = {
      for (final name in out.keys)
        name: name == 'none'
            ? await maker.generate('plain', 'm1')
            : await maker.generate(name, 'm2'),
    };
    expect(made, out);
    expect(asked, answers.keys.toSet());
    expect(filesOf(dart), filesOf(python));
    final reports = CoverageReports(maker.all.subjects);
    expect([
      reports.lines('leetcode-patterns'),
      reports.lines('leetcode-patterns', 'm2'),
      reports.lines('leetcode-patterns', 'm9'),
      reports.lines('plain'),
    ], twin['lines']);
  });
}
