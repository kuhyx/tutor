/// Many edits of cards, one after the other, give the same answers, refusals
/// and files as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_mover.dart';
import 'package:tutor_server/src/card_splitter.dart';
import 'package:tutor_server/src/card_undo.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/wiki.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

const _pages = {
  'https://a.org/oil':
      'The oil cools the moving parts of the engine. A piston moves up and '
      'down in the cylinder. The spark plug lights the fuel.',
  'https://a.org/gear':
      'The gear box changes the speed of the wheels. A clutch parts the '
      'engine from the gear box while the driver changes gear.',
};
const _fronts = [
  'What cools the engine?', 'What does a piston do?', 'Why an awful clutch?',
  'What lights the fuel?', 'What is hot? What is cold?', ' ', //
  'What does a gear box change?', 'Żółw: co robi olej?',
];
const _backs = [
  'The oil cools the moving parts.', 'The piston moves up and down.',
  'The spark plug lights the fuel.', 'The gear box changes the speed.',
  'The clutch parts the engine from the gear box.', 'Usually oil.', '', //
];
const _urls = [
  '', 'https://a.org/oil', 'https://a.org/gear', 'https://a.org/none', //
  'ftp://a.org/oil',
];
const _quotes = ['', 'oil cools', 'gear box speed', 'piston cylinder', 'zebra'];
final List<String> _ids = [
  for (final prefix in ['', 'b-', 'c-'])
    for (var n = 0; n < 6; n++)
      '${prefix}k${n}m${['', 'b-', 'c-'].indexOf(prefix)}',
  for (final prefix in ['', 'b-', 'c-'])
    for (final tail in ['', '-2'])
      for (final front in ['what-cools-the-engine', 'what-lights-the-fuel'])
        '$prefix$front$tail',
  'no-such-card',
];
final String _tall = 'The oil cools the moving parts ${'and runs ' * 90}';

/// A good card for most parts: its words are on its page.
Json _part() => rarely(3) ? _anyPart() : {..._anyPart(), ...one(_good)};

Json _anyPart() => {
  'front': one(_fronts),
  'back': rarely(6) ? '$_tall${rarely(2) ? 'stubborn' : ''}' : one(_backs),
  'source': one(_urls),
  'quote': one(_quotes),
  if (rarely()) 'mnemonic': ' a  hint ',
};

const _good = [
  {
    'front': 'What cools the engine?',
    'back': 'The oil cools the moving parts.',
    'source': 'https://a.org/oil',
    'quote': 'oil cools',
  },
  {
    'front': 'What lights the fuel?',
    'back': 'The spark plug lights the fuel.',
    'source': 'https://a.org/oil',
    'quote': 'spark plug fuel',
  },
  {
    'front': 'What does a gear box change?',
    'back': 'The gear box changes the speed.',
    'source': 'https://a.org/gear',
    'quote': 'gear box speed',
  },
];

const Json _drawing = {
  'side': 'back',
  'figure': null,
  'shader': {
    'title': 't',
    'source': 'void main() { gl_FragColor = vec4(1.0); }',
  },
};

Json _body() {
  final id = one(_ids);
  return {
    'subject': rarely(20) ? 'bad id' : 'car',
    'card': rarely(3) ? null : id,
    'module': rarely()
        ? one(['m0', 'm9'])
        : id.startsWith('b-')
        ? 'm1'
        : id.startsWith('c-')
        ? 'm2'
        : 'm0',
    'front': rarely(3) ? one(_fronts) : 'What cools the engine?',
    'back': rarely(20)
        ? 3
        : rarely(3)
        ? one(_backs)
        : 'The oil cools the moving parts.',
    'source': 'https://a.org/oil',
    'excerpt': rarely() ? 'not there' : 'The oil cools the moving parts',
    if (!rarely()) 'requires': rarely(3) ? [one(_ids)] : const <String>[],
    if (rarely(4)) 'mnemonic': one<Object?>(['', ' an  aid', 5, null]),
    if (rarely(4)) 'code': one<Object?>(['  a = 1\n', '', 'x' * 60, null, 7]),
    if (rarely(4))
      'visual': one<Object?>([
        _drawing,
        '',
        null,
        {'side': 'top'},
      ]),
  };
}

Json _ref() => {'subject': 'car', 'card': one(_ids)};

List<Object?> _step() => switch (chance.nextInt(12)) {
  0 || 1 => ['edit', _body()],
  2 => ['restore', _ref()],
  3 => ['drop', _ref()],
  4 => ['rewrite', one(_ids), _part()..remove('mnemonic')],
  5 => [
    'mnemonic',
    one(_ids),
    one(['', 'an aid', ' two  aids']),
  ],
  6 => [
    'draw',
    {
      one(_ids): one<Object?>([
        _drawing,
        <String, Object?>{},
        {'side': 'up'},
      ]),
    },
  ],
  7 => [
    'add',
    {
      ..._part()..remove('mnemonic'),
      'topic': one(['m0', 'Topic  1', 'topic 2', 'm9']),
      if (rarely(3)) 'origin': 'rework:x',
      if (rarely(3)) 'code_built': true,
    },
  ],
  8 => ['remove', one(_ids)],
  9 => [
    'requires',
    one(_ids),
    [for (var n = chance.nextInt(3); n > 0; n--) one(_ids)],
  ],
  10 => [
    'move',
    one(_ids),
    one(['', '', 'm0', 'm1', 'Topic 2', 'zz']),
    if (rarely(3)) one(_ids) else '',
    if (rarely(3)) one(_ids) else '',
  ],
  _ => [
    one(['split', 'prereq']),
    one(_ids),
    [for (var n = 1 + chance.nextInt(3); n > 0; n--) _part()],
  ],
};

List<CardPart> _parts(Object? raw) => [
  for (final part in (raw! as List<Object?>).cast<Json>())
    CardPart(
      front: part['front']! as String,
      back: part['back']! as String,
      source: part['source']! as String,
      quote: part['quote']! as String,
      mnemonic: part['mnemonic'] as String? ?? '',
    ),
];

Future<Object?> _run(CardEditor editor, List<Object?> step) async {
  final (undo, mover, splitter) = (
    CardUndo(editor),
    CardMover(editor),
    CardSplitter(editor),
  );
  String text(Json raw, String key) => raw[key] as String? ?? '';
  return switch (step) {
    ['edit', final Json body] => await editor.edit(body),
    ['restore', final Json body] => undo.restore(body),
    ['drop', final Json body] => undo.remove(body),
    ['rewrite', final String id, final Json to] => (await editor.rewrite(
      'car',
      id,
      front: text(to, 'front'),
      back: text(to, 'back'),
      source: text(to, 'source'),
      quote: text(to, 'quote'),
    )).rev,
    ['mnemonic', final String id, final String aid] =>
      (await editor.setMnemonic('car', id, aid)).rev,
    ['draw', final Json all] => [...editor.draw('car', all).keys],
    ['add', final Json raw] => (await editor.add(
      'car',
      CardDraft(
        topic: text(raw, 'topic'),
        front: text(raw, 'front'),
        back: text(raw, 'back'),
        source: text(raw, 'source'),
        quote: text(raw, 'quote'),
        origin: text(raw, 'origin'),
        isBuilt: raw['code_built'] == true,
      ),
    )).$1,
    ['remove', final String id] => editor.removeAll('car', [id]).first.tutor,
    ['requires', final String id, final List<Object?> ids] =>
      mover.setRequires('car', id, ids.cast<String>()).$2,
    [
      'move',
      final String id,
      final String topic,
      final String before,
      final String after,
    ] =>
      mover.move('car', id, topic, before: before, after: after).order,
    ['split', final String id, final parts] => (await splitter.split(
      'car',
      id,
      _parts(parts),
    )).$2,
    ['prereq', final String id, final parts] => (await splitter.addBefore(
      'car',
      id,
      _parts(parts),
    )).$2,
    _ => fail('no such step: $step'),
  };
}

void main() {
  test('1200 edits are the same as in Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_edits');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final python = Directory('${home.path}/python')..createSync();
    final dart = Directory('${home.path}/dart');
    final steps = [for (var n = 0; n < 1200; n++) _step()];
    final twin =
        (await askPython('edits_twin.py', {
              'root': python.path,
              'copy': dart.path,
              'key': key.path,
              'pages': _pages,
              'steps': steps,
            }))!
            as Json;
    final answers = {
      for (final call
          in (twin['calls']! as List<Object?>).cast<List<Object?>>())
        jsonEncode(call.sublist(0, 3)): call[3],
    };
    Future<Json> model(String rules, String prompt, Json form) async {
      final found = answers[jsonEncode([rules, prompt, form])];
      if (found == null) fail('Python never asked:\n$rules\n$prompt');
      return found as Json;
    }

    final sources = Sources(
      Directory('${home.path}/sources'),
      warn: printOnFailure,
      get: (url) async => switch (_pages[url]) {
        final String text => (body: utf8.encode(text), type: 'text/plain'),
        _ => throw const FetchError('gone'),
      },
    );
    final editor = CardEditor(
      Curriculum(
        state: LearnedState(dart, keyFile: key, warn: printOnFailure),
        clock: () => 1700000000000,
        models: modelsOf(model),
        wiki: Wiki(
          Directory('${home.path}/wiki'),
          sources,
          fetch: (_) async => utf8.encode('{}'),
        ),
        phase: TheoryPhase(file: File(''), keyFile: key, warn: printOnFailure),
        device: 'pc',
      ),
    );
    final expected = twin['out']! as List<Object?>;
    final done = <String, int>{};
    for (final (at, step) in steps.indexed) {
      Object? result;
      try {
        result = await _run(editor, step);
        done.update('${step[0]}', (n) => n + 1, ifAbsent: () => 1);
      } on RequestError catch (error) {
        result = [error.code.word, error.message];
      }
      expect(result, expected[at], reason: 'step $at: $step');
    }
    expect(done, hasLength(12), reason: '$done'); // each kind worked once
    expect(done.values.reduce(min), greaterThan(1), reason: '$done');
    expect(filesOf(dart), filesOf(python));
  });
}
