import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/session/answers.dart' show pickedMarker;
import 'package:tutor/site/sample_deck.dart';
import 'package:tutor/site/site_deck.dart';
import 'package:tutor/site/site_prompt.dart';
import 'package:tutor/site/site_services.dart';
import 'package:tutor/site/site_shell.dart';
import 'package:tutor/site/site_worker.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/ui/display_size_dialog.dart';

Json _card(String id, {String? module, String? mnemonic}) => {
  'id': id,
  'front': 'front $id',
  'back': 'back $id',
  'source': 'https://example.org/$id',
  'excerpt': 'excerpt $id',
  'module': ?module,
  'mnemonic': ?mnemonic,
};

Json _data(Json result) => result['data']! as Json;

String _reply(Json reply) => 'Sure:\n```json\n${jsonEncode(reply)}\n```';

void main() {
  group('parseDeck', () {
    test('reads a plain list and names it after the file', () {
      final deck = parseDeck(
        jsonEncode([_card('a', mnemonic: 'm')]),
        name: 'My Deck.json',
        now: 1,
      );
      expect(deck.id, 'my-deck');
      expect((deck.node['cards']! as Json).keys, ['a']);
    });

    test('refuses what it cannot read', () {
      for (final bad in [
        'nope',
        '{}',
        '[]',
        '[1]',
        jsonEncode([
          {'id': 'a'},
        ]),
        jsonEncode([_card('a'), _card('a')]),
        jsonEncode([
          {..._card('a'), 'source': 'http://example.org'},
        ]),
      ]) {
        expect(
          () => parseDeck(bad, name: 'x', now: 1),
          throwsFormatException,
          reason: bad,
        );
      }
    });

    test('slugOf keeps an id for any text', () {
      expect(slugOf('żź'), startsWith('d'));
      expect(slugOf('a' * 50).length, 40);
    });
  });

  group('the model step', () {
    test('parseReply finds the turn inside other words', () {
      final reply = parseReply(
        _reply({
          'message': 'hi',
          'questions': ['q', 1],
          'choices': [
            ['y', 2],
            3,
          ],
          'check_result': {'passed': true},
          'card_done': true,
        }),
      );
      expect(reply!['questions'], ['q']);
      expect(reply['choices'], [
        ['y'],
        <String>[],
      ]);
      expect(reply['card_done'], isTrue);
    });

    test('parseReply leaves ordinary answers alone', () {
      for (final text in ['I think so', '{nope}', '{"message": " "}', '{}']) {
        expect(parseReply(text), isNull, reason: text);
      }
    });

    test('the prompt holds the card and the turns', () {
      final prompt = sitePrompt(_card('a', mnemonic: 'm'), [
        {'role': 'learner', 'text': 'mine'},
        {
          'role': 'tutor',
          'text': 'theirs',
          'questions': ['why?'],
        },
        {'role': 'card', 'text': 'skipped'},
      ]);
      expect(prompt, contains('LEARNER: mine'));
      expect(prompt, contains('TUTOR: theirs\n- why?'));
      expect(prompt, contains('mnemonic: m'));
      expect(prompt, isNot(contains('skipped')));
    });
  });

  group('the local tutor', () {
    late MemoryKv kv;
    late Site site;

    setUp(() async {
      kv = MemoryKv();
      site = await Site.open(kv);
    });

    Future<Json> call(String kind, [Json body = const {}]) =>
        site.tutor.call(kind, body);
    String subject() => slugOf('How learning sticks');
    Json meta(String sid) =>
        site.db.read('${Paths.session(sid)}/meta')! as Json;

    test('a session teaches, checks and moves on', () async {
      expect(site.tutor.prompt(), isNull);
      final sid =
          _data(await call('session_start', {'subject': subject()}))['session']!
              as String;
      final card = (meta(sid)['card']! as Json)['id']! as String;
      expect(site.tutor.prompt(), contains('# Target card'));
      // The same start again returns the live session.
      expect(
        _data(await call('session_start', {'subject': subject()}))['session'],
        sid,
      );
      await call('session_resume', {'session': sid});
      await call('message', {'session': sid, 'text': 'my answer'});
      await call('message', {'session': sid, 'text': '$siteNo $pickedMarker'});
      // A hint keeps the answer back.
      await call('message', {'session': sid, 'text': 'Hint'});
      expect(meta(sid)['card_done'], isFalse);
      await call('message', {
        'session': sid,
        'text': _reply({'message': 'a hint'}),
      });
      expect(meta(sid)['card_done'], isFalse);
      await call('message', {'session': sid, 'text': '$siteYes $pickedMarker'});
      expect(meta(sid)['card_done'], isTrue);
      await call('card_done', {'subject': subject(), 'card': card});
      await call('card_done', {
        'subject': subject(),
        'card': card,
        'done': false,
      });
      await call('next', {'session': sid});
      expect((meta(sid)['card']! as Json)['id'], isNot(card));
      await call('stop', {'session': sid});
      expect(meta(sid)['stopped'], isTrue);
      expect(site.tutor.prompt(), isNull);
      expect((await call('next', {'session': sid}))['ok'], isFalse);
      expect(
        (await call('message', {'session': sid, 'text': 'x'}))['ok'],
        isFalse,
      );
      await call('stop', {'session': '20200101-000000-abcd'});
    });

    test('History lists a stopped session and opens it', () async {
      final sid =
          _data(await call('session_start', {'subject': subject()}))['session']!
              as String;
      await call('message', {'session': sid, 'text': 'my answer'});
      await call('stop', {'session': sid});
      final history = site.services.history;
      final row = (await history.load()).single;
      expect(row.sid, sid);
      expect(row.row.stopped, isTrue);
      final opened = await history.transcript(sid);
      expect(
        opened.view.messages.map((m) => m.message.text),
        contains('my answer'),
      );
    });

    test('a module or card start replaces the live session', () async {
      final cards = site.db.read('${Paths.subject(subject())}/cards')! as Json;
      final first =
          _data(await call('session_start', {'subject': subject()}))['session']!
              as String;
      final shown = (meta(first)['card']! as Json)['id']! as String;
      final module = (cards[shown]! as Json)['module']! as String;
      final other = cards.values.cast<Json>().firstWhere(
        (c) => c['module'] != module,
      );
      // The module on screen is the live session; another one replaces it.
      expect(
        _data(
          await call('session_start', {'subject': subject(), 'module': module}),
        )['session'],
        first,
      );
      final next =
          _data(
                await call('session_start', {
                  'subject': subject(),
                  'module': other['module'],
                }),
              )['session']!
              as String;
      expect(meta(first)['stopped'], isTrue);
      expect(
        (cards[(meta(next)['card']! as Json)['id']]! as Json)['module'],
        other['module'],
      );
      final shownNext = (meta(next)['card']! as Json)['id']! as String;
      // Naming the card on screen keeps the session; another replaces it.
      Future<Object?> start(String card) async => _data(
        await call('session_start', {'subject': subject(), 'card': card}),
      )['session'];
      expect(await start(shownNext), next);
      expect(await start(shown), isNot(next));
    });

    test('runs out of cards', () async {
      var last = await call('session_start', {'subject': subject()});
      final sid = _data(last)['session']! as String;
      for (var i = 0; i < 20 && last['ok'] == true; i++) {
        final id = (meta(sid)['card']! as Json)['id']! as String;
        await call('card_done', {'subject': subject(), 'card': id});
        last = await call('next', {'session': sid});
      }
      expect(last['ok'], isFalse);
      expect((await call('session_start', {'subject': 'none'}))['ok'], isFalse);
    });

    test('drills with the deck answers', () async {
      final drill = await call('drill_next', {'subject': subject()});
      final answered = await call('drill_answer', {
        'prompt_id': _data(drill)['prompt_id'],
        'choice': 0,
      });
      expect(answered['ok'], isTrue);
      expect(
        (await call('drill_answer', {'prompt_id': 'gone'}))['ok'],
        isFalse,
      );
      expect((await call('drill_next', {'subject': 'none'}))['ok'], isFalse);
      expect((await call('drill_next'))['ok'], isTrue);
    });

    test('archives a subject and undoes it', () async {
      final path = Paths.subject(subject());
      await call('session_start', {'subject': subject()});
      await call('subject_archive', {'subject': subject()});
      expect(site.db.read(path), isNull);
      await call('subject_archive', {'subject': subject()});
      await call('subject_unarchive', {'subject': subject()});
      expect(site.db.read(path), isNotNull);
    });

    test('refuses what needs the PC', () async {
      expect((await call('mock'))['ok'], isFalse);
    });

    test('a deck file is added and kept over a reload', () async {
      site.addDeckBytes(
        utf8.encode(
          jsonEncode({
            'title': 'Mine',
            'cards': [_card('a')],
          }),
        ),
        name: 'x.json',
      );
      await site.db.settled();
      final again = await Site.open(kv);
      expect(again.db.read(Paths.subject('mine')), isNotNull);
      expect(sampleDeck, contains('wikipedia'));
    });

    test('the database answers requests like the PC', () async {
      final client = site.db.client;
      await client.put('${Paths.requests}/r1', {
        'req': {'kind': 'drill_next', 'body': <String, Object>{}},
      });
      await client.put('${Paths.requests}/r2', {
        'req': {
          'kind': 'drill_answer',
          'body': {'prompt_id': 'a b'},
        },
      });
      await client.put('${Paths.requests}/r3', 'not a request');
      await site.db.settled();
      expect(
        (site.db.read('${Paths.requests}/r1/result')! as Json)['ok'],
        isTrue,
      );
      expect(site.db.read('${Paths.requests}/r2/result'), isNotNull);

      await client.patch('a', {
        'x': 1,
        'at': {'.sv': 'timestamp'},
      });
      expect(site.db.read('a/at'), isA<int>());
      expect(await client.get('a', query: {'shallow': 'true'}), {
        'x': true,
        'at': true,
      });
      expect(await client.get('a', query: {'startAt': '"x"'}), {'x': 1});
      expect(await client.get('a', query: {'startAt': '"z"'}), isNull);
      await client.delete('a');
      expect(site.db.read('a'), isNull);

      expect(site.db.stream.client, same(client));
      final events = <RtdbEvent>[];
      final sub = site.db.stream.listen('b').listen(events.add);
      await Future<void>.delayed(Duration.zero);
      site.db.write('b', 1);
      site.db.write('c', 1);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(events.whereType<RtdbPut>(), hasLength(2));
    });

    test('a worker that throws is answered as failed', () async {
      site.db.worker = (_, _) async => throw StateError('x');
      await site.db.client.put('${Paths.requests}/r', {
        'req': {'kind': 'k'},
      });
      await site.db.settled();
      expect(
        (site.db.read('${Paths.requests}/r/result')! as Json)['code'],
        'worker_error',
      );
    });
  });

  testWidgets('the bar adds a deck and copies the prompt', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final site = await tester.runAsync(() => Site.open(MemoryKv()));
    ({String name, List<int> bytes})? file;
    await tester.pumpWidget(SiteShell(site: site!, pick: () async => file));
    await tester.pump(const Duration(seconds: 1));

    Future<void> tap(IconData icon) async {
      await tester.tap(find.byIcon(icon));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> said(String label) async {
      expect(find.bySemanticsLabel(RegExp(label)), findsWidgets);
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
          .removeCurrentSnackBar();
      await tester.pump(const Duration(seconds: 1));
    }

    final handle = tester.ensureSemantics();
    await tap(Icons.content_copy);
    await said('Start a session');
    await tap(Icons.upload_file);
    expect(find.byType(SnackBar), findsNothing);
    file = (name: 'bad.json', bytes: utf8.encode('[]'));
    await tap(Icons.upload_file);
    await said('Not a deck file');
    file = (name: 'good.json', bytes: utf8.encode(jsonEncode([_card('a')])));
    await tap(Icons.upload_file);
    await said('Deck added');

    await tester.runAsync(
      () => site.tutor.call('session_start', {'subject': 'good'}),
    );
    await tap(Icons.content_copy);
    await said('Prompt copied');
    expect(copied, contains('front a'));

    // The app's own dialogs find its zoom (they crashed in a second app).
    unawaited(showDisplaySize(tester.element(find.byIcon(Icons.more_vert))));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.byType(Slider), findsOneWidget);

    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });
}
