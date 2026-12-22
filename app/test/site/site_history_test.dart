import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/site/site_deck.dart';
import 'package:tutor/site/site_services.dart';
import 'package:tutor/storage/kv_store.dart';

Json _data(Json result) => result['data']! as Json;

void main() {
  group('past sessions', () {
    late Site site;

    setUp(() async {
      site = await Site.open(MemoryKv());
    });

    Future<Json> call(String kind, [Json body = const {}]) =>
        site.tutor.call(kind, body);
    String subject() => slugOf('How learning sticks');
    Json meta(String sid) =>
        site.db.read('${Paths.session(sid)}/meta')! as Json;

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

    test('Continue makes a past session live again', () async {
      Future<String> start(String card) async =>
          _data(
                await call('session_start', {
                  'subject': subject(),
                  'card': card,
                }),
              )['session']!
              as String;
      final cards = site.db.read('${Paths.subject(subject())}/cards')! as Json;
      final first = await start(cards.keys.first);
      final second = await start(cards.keys.last);
      expect(meta(first)['stopped'], isTrue);
      expect((await call('session_resume', {'session': first}))['ok'], isTrue);
      expect(meta(first)['stopped'], isNot(true));
      expect(meta(second)['stopped'], isTrue);
      expect(
        site.tutor.prompt(),
        contains('question: ${(cards.values.first! as Json)['front']}'),
      );
      expect(
        (await call('message', {'session': first, 'text': 'x'}))['ok'],
        isTrue,
      );
      const gone = '20200101-000000-abcd';
      expect((await call('session_resume', {'session': gone}))['ok'], isFalse);
    });

    test('a mark by hand shows in History and can be undone', () async {
      final sid =
          _data(await call('session_start', {'subject': subject()}))['session']!
              as String;
      final card = (meta(sid)['card']! as Json)['id']! as String;
      Future<(bool, bool)> marked() async {
        final c = (await site.services.history.load()).single.row.cards.single;
        return (c.done, c.doneHere);
      }

      Future<Json> mark({required bool done}) =>
          call('card_done', {'subject': subject(), 'card': card, 'done': done});

      await mark(done: true);
      expect(await marked(), (true, true));
      expect(meta(sid)['card_done'], isTrue);
      await mark(done: false);
      expect(await marked(), (false, true));
      expect(meta(sid)['card_done'], isFalse);
      // Marked again after the session ended.
      await call('stop', {'session': sid});
      await mark(done: true);
      expect(await marked(), (true, true));
    });
  });
}
