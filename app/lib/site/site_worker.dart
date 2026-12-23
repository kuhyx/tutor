/// The stand-in for the PC worker: the model-free parts of a session. It
/// shows a card's source and asks its question, lets the learner judge the
/// answer, takes a pasted model reply as the tutor's turn, schedules the
/// card, and runs the drill.
library;

import 'dart:math';

import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/session/answers.dart' show pickedMarker;
import 'package:tutor/site/site_db.dart';
import 'package:tutor/site/site_prompt.dart';
import 'package:tutor/site/site_taught.dart';

/// The learner's own "I had it" and "not yet" (no words to translate).
const siteYes = '✓';

/// See [siteYes].
const siteNo = '✗';

/// Answers the app's requests over [db].
class SiteTutor {
  /// Creates the worker; [now] and [random] are for tests.
  new(this.db, this.events, {DateTime Function()? now, Random? random})
    : now = now ?? DateTime.now,
      random = random ?? Random();

  /// The tree.
  final SiteDb db;

  /// Where taught cards are recorded (the app schedules them from it).
  final EventLog events;

  /// The clock.
  final DateTime Function() now;

  /// Shuffles drill options.
  final Random random;

  final _drills = <String, int>{};

  /// [SiteWorker].
  Future<Json> call(String kind, Json body) async {
    final result = await _answer(kind, body);
    await stampDone(db, events);
    return result;
  }

  Future<Json> _answer(String kind, Json body) async {
    switch (kind) {
      case 'session_start':
        return await _start(body);
      case 'session_resume':
        return _resume('${body['session']}');
      case 'message':
        return await _message('${body['session']}', '${body['text']}');
      case 'next':
        return await _next('${body['session']}');
      case 'stop':
        _stop('${body['session']}');
        return _ok();
      case 'card_done':
        await _mark(
          '${body['subject']}',
          '${body['card']}',
          done: body['done'] != false,
        );
        return _ok();
      case 'subject_archive':
        return _move('${body['subject']}', Paths.subjects, _archived);
      case 'subject_unarchive':
        return _move('${body['subject']}', _archived, Paths.subjects);
      case 'drill_next':
        return _drill(body['subject'] as String?);
      case 'drill_answer':
        return _drillAnswer('${body['prompt_id']}', body['choice']);
      default:
        return {'ok': false, 'code': 'bad_request'};
    }
  }

  static const _archived = '${Paths.root}/archived';

  // Archives a subject, or undoes it: the node moves, the catalog reloads.
  Json _move(String subject, String from, String to) {
    final node = db.read('$from/$subject');
    if (node == null) return _ok();
    if (_liveSubject() == subject) {
      if (_liveSid case final sid?) _stop(sid);
    }
    final catalog = db.read('${Paths.rev}/catalog') as int? ?? 0;
    db
      ..write('$to/$subject', node)
      ..write('$from/$subject', null)
      ..write('${Paths.rev}/catalog', catalog + 1);
    return _ok();
  }

  /// The prompt for the live session's next turn, or null with no card on
  /// screen.
  String? prompt() {
    final sid = _liveSid;
    if (sid == null) return null;
    final meta = _meta(sid);
    final card = db.read(
      '${Paths.subject('${meta['subject']}')}/cards/${_cardId(meta)}',
    );
    if (card is! Map<String, dynamic>) return null;
    // Only this card's turns: those after its `card` message.
    final msgs = _msgs(sid);
    final from = msgs.lastIndexWhere((m) => m['role'] == 'card');
    return sitePrompt(card, msgs.skip(from + 1));
  }

  Json _ok([Json? data]) => {
    'ok': true,
    'at': now().millisecondsSinceEpoch,
    'data': data ?? <String, Object?>{},
  };

  static const _noCard = <String, Object?>{'ok': false, 'code': 'no_card_left'};
  static const _notLive = <String, Object?>{'ok': false, 'code': 'not_live'};

  String? get _liveSid {
    final live = db.read('${Paths.root}/live');
    return live is Map<String, dynamic> ? live['session'] as String? : null;
  }

  Json _meta(String sid) =>
      (db.read('${Paths.session(sid)}/meta') as Json?) ?? <String, Object?>{};

  String? _cardId(Json meta) => (meta['card'] as Json?)?['id'] as String?;

  List<Json> _msgs(String sid) {
    final all = db.read('${Paths.session(sid)}/msgs') as Json? ?? const {};
    return [for (final k in all.keys.toList()..sort()) all[k]! as Json];
  }

  Json _cards(String subject) =>
      db.read('${Paths.subject(subject)}/cards') as Json? ?? const {};

  Future<Set<String>> _done(String subject) async => {
    for (final (of, card) in await taughtCards(events))
      if (of == subject) card,
  };

  // The first not-yet-taught card, in module then card order.
  Future<String?> _pick(String subject, {String? module, String? skip}) async {
    final cards = _cards(subject);
    final done = await _done(subject);
    final plan = db.read('${Paths.subject(subject)}/plan') as Json?;
    final order = [
      for (final m in plan?['modules'] as List? ?? const [])
        '${(m as Json)['id']}',
    ];
    int rank(String id) {
      final c = cards[id]! as Json;
      return order.indexOf('${c['module']}') * 100000 + (c['order']! as int);
    }

    final open = [
      for (final id in cards.keys)
        if (!done.contains(id) &&
            id != skip &&
            (module == null || (cards[id]! as Json)['module'] == module))
          id,
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    return open.firstOrNull;
  }

  Future<Json> _start(Json body) async {
    final subject = body['subject'] as String? ?? _liveSubject();
    if (subject == null) return _noCard;
    final module = body['module'] as String?;
    var card = body['card'] as String?;
    final sid = _liveSid;
    if (sid != null) {
      final meta = _meta(sid);
      final same =
          meta['subject'] == subject &&
          meta['stopped'] != true &&
          (card == null || card == _cardId(meta)) &&
          (module == null ||
              (_cards(subject)[_cardId(meta)] as Json?)?['module'] == module);
      if (same) return _ok({'session': sid});
    }
    card ??= await _pick(subject, module: module);
    if (card == null || _cards(subject)[card] == null) return _noCard;
    if (sid != null) _stop(sid);
    final at = now();
    String two(int v) => '$v'.padLeft(2, '0');
    final id =
        '${at.year}${two(at.month)}${two(at.day)}-'
        '${two(at.hour)}${two(at.minute)}${two(at.second)}-'
        '${random.nextInt(0x10000).toRadixString(16).padLeft(4, '0')}';
    db
      ..write(Paths.session(id), {
        'meta': {
          'subject': subject,
          'started': at.millisecondsSinceEpoch,
          'n': 0,
          'rev': 0,
          'clock': {'active_seconds': 0, 'reply_timeout_s': 600},
        },
      })
      ..write('${Paths.root}/live', {'session': id, 'subject': subject})
      ..write('${Paths.root}/prefs/current_subject', subject);
    _show(id, card);
    return _ok({'session': id});
  }

  String? _liveSubject() =>
      db.read('${Paths.root}/prefs/current_subject') as String?;

  // Puts [card] on screen: its header, its source and its question.
  void _show(String sid, String card) {
    final meta = _meta(sid);
    final c = _cards('${meta['subject']}')[card]! as Json;
    meta['card'] = {'id': card, 'front': c['front']};
    meta['card_done'] = false;
    db
      ..write('${Paths.session(sid)}/meta', meta)
      ..write('${Paths.root}/live/card', card);
    _add(sid, {'role': 'card', 'text': c['front'], 'card_id': card});
    _add(sid, {
      'role': 'tutor',
      'text': _source(c),
      'questions': [c['front']],
    });
    _index(sid);
  }

  // The app's markdown has no quotes and no links (`session/markdown.dart`).
  String _source(Json c) => '“${c['excerpt']}”\n\n${c['source']}';

  void _add(String sid, Json msg) {
    final meta = _meta(sid);
    final n = (meta['n'] as int? ?? 0) + 1;
    msg['at'] = now().millisecondsSinceEpoch;
    db.write('${Paths.session(sid)}/msgs/m${'$n'.padLeft(4, '0')}', msg);
    meta['n'] = n;
    meta['rev'] = (meta['rev'] as int? ?? 0) + 1;
    db.write('${Paths.session(sid)}/meta', meta);
  }

  Future<Json> _message(String sid, String text) async {
    final meta = _meta(sid);
    final id = _cardId(meta);
    if (sid != _liveSid || id == null) return _notLive;
    final card = _cards('${meta['subject']}')[id] as Json?;
    if (card == null) return _notLive;
    final reply = parseReply(text);
    var done = false;
    if (reply != null) {
      done = reply['card_done'] == true;
      _add(sid, {'role': 'tutor', ...reply});
    } else {
      _add(sid, {'role': 'learner', 'text': text});
      if (text.contains('$siteYes $pickedMarker')) {
        done = true;
        _add(sid, {'role': 'tutor', 'text': siteYes, 'card_done': true});
      } else if (text.contains('$siteNo $pickedMarker')) {
        _add(sid, {
          'role': 'tutor',
          'text': _source(card),
          'questions': [card['front']],
        });
      } else if (text == 'Hint') {
        _add(sid, {
          'role': 'tutor',
          'text': _hint(card),
          'questions': [card['front']],
        });
      } else {
        _add(sid, {
          'role': 'tutor',
          'text': '**${card['back']}**',
          'questions': ['$siteYes / $siteNo ?'],
          'choices': [
            [siteYes, siteNo],
          ],
        });
      }
    }
    if (done) {
      await _taught('${meta['subject']}', id, session: sid);
      final after = _meta(sid)..['card_done'] = true;
      db.write('${Paths.session(sid)}/meta', after);
      _index(sid);
    }
    return _ok({'session': sid});
  }

  // The deck's memory aid, or else each answer word cut to its first letter.
  String _hint(Json card) =>
      card['mnemonic'] as String? ??
      '${card['back']}'.replaceAllMapped(
        RegExp(r'\b(\w)(\w+)'),
        (m) => '${m[1]}${'·' * m[2]!.length}',
      );

  Future<void> _taught(
    String subject,
    String card, {
    String? session,
    bool done = true,
  }) => recordTaught(
    events,
    subject,
    card,
    at: now().millisecondsSinceEpoch,
    session: session,
    done: done,
  );

  // The learner's own "done" or "not done"; on the live card it also ends or
  // reopens that card.
  Future<void> _mark(String subject, String card, {required bool done}) async {
    final sid = _liveSid;
    final meta = sid == null ? null : _meta(sid);
    final live =
        meta != null && meta['subject'] == subject && _cardId(meta) == card;
    await _taught(subject, card, session: live ? sid : null, done: done);
    if (live) {
      db.write('${Paths.session(sid!)}/meta', meta..['card_done'] = done);
      _index(sid);
    }
  }

  Future<Json> _next(String sid) async {
    final meta = _meta(sid);
    if (sid != _liveSid) return _notLive;
    final card = await _pick('${meta['subject']}', skip: _cardId(meta));
    if (card == null) return _noCard;
    _show(sid, card);
    return _ok({'session': sid});
  }

  // Continue on a past session: it is the live one again, on its last card.
  Json _resume(String sid) {
    final meta = _meta(sid);
    final subject = '${meta['subject']}';
    final card = meta.isEmpty ? null : _cardId(meta);
    if (card == null || _cards(subject)[card] == null) return _noCard;
    if (sid != _liveSid) {
      if (_liveSid case final other?) _stop(other);
      db
        ..write('${Paths.session(sid)}/meta', meta..remove('stopped'))
        ..write('${Paths.root}/live', {
          'session': sid,
          'subject': subject,
          'card': card,
        })
        ..write('${Paths.root}/prefs/current_subject', subject);
      _index(sid);
    }
    return _ok({'session': sid});
  }

  void _stop(String sid) {
    final meta = _meta(sid);
    if (meta.isEmpty) return;
    db.write('${Paths.session(sid)}/meta', meta..['stopped'] = true);
    _index(sid, stopped: true);
    if (sid == _liveSid) db.write('${Paths.root}/live', null);
  }

  void _index(String sid, {bool stopped = false}) {
    final meta = _meta(sid);
    final cards = <String, Json>{};
    for (final m in _msgs(sid)) {
      final id = m['card_id'] as String?;
      if (m['role'] == 'card' && id != null) {
        cards[id] = {'id': id, 'front': m['text']};
      }
    }
    final old = db.read('${Paths.root}/session_index/$sid') as Json?;
    final doneBefore = {
      for (final c in old?['cards'] as List? ?? const [])
        if ((c as Json)['done_here'] == true) c['id'],
    };
    if (meta['card_done'] == true) doneBefore.add(_cardId(meta));
    String two(int v) => '$v'.padLeft(2, '0');
    final at = DateTime.fromMillisecondsSinceEpoch(meta['started']! as int);
    db.write('${Paths.root}/session_index/$sid', {
      'started':
          '${at.year}-${two(at.month)}-${two(at.day)} '
          '${two(at.hour)}:${two(at.minute)}',
      'subject': meta['subject'],
      'cards': [
        for (final c in cards.values)
          {
            ...c,
            'done': doneBefore.contains(c['id']),
            'done_here': doneBefore.contains(c['id']),
          },
      ],
      'active_minutes': 0,
      'credited_minutes': 0,
      'stopped': stopped,
      'auto_archived': false,
      'rev': meta['rev'],
    });
  }

  // Multiple choice from the deck itself: the other cards' answers are the
  // wrong options.
  Json _drill(String? wanted) {
    final subjects = db.read(Paths.subjects) as Json? ?? const {};
    final pool = [
      for (final s in subjects.keys)
        if (wanted == null || s == wanted)
          for (final id in _cards(s).keys) (s, id),
    ];
    if (pool.isEmpty) return _noCard;
    final (subject, id) = pool[random.nextInt(pool.length)];
    final card = _cards(subject)[id]! as Json;
    final others = [
      for (final e in _cards(subject).entries)
        if (e.key != id) '${(e.value as Json)['back']}',
    ]..shuffle(random);
    final options = ['${card['back']}', ...others.take(3)]..shuffle(random);
    final prompt = 'p${_drills.length}';
    _drills['$prompt $subject $id'] = options.indexOf('${card['back']}');
    return _ok({
      'prompt_id': '$prompt $subject $id',
      'card': {'subject': subject, 'id': id, 'front': card['front']},
      'options': options,
      'today': {'active_min': 0, 'credited_min': 0},
    });
  }

  Json _drillAnswer(String prompt, Object? choice) {
    final answer = _drills[prompt];
    final parts = prompt.split(' ');
    if (answer == null) return {'ok': false, 'code': 'unknown_prompt'};
    final card = _cards(parts[1])[parts[2]]! as Json;
    return _ok({
      'correct': choice == answer,
      'answer_index': answer,
      'back': card['back'],
      'excerpt': card['excerpt'],
      'source': card['source'],
      'today': {'active_min': 0, 'credited_min': 0},
    });
  }
}
