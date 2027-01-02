/// A drawing for each live card that has none.
///
/// One call draws a few cards of one subject. Code checks each drawing, and a
/// refused one goes back once with the reason. Cards that are not taught yet
/// come first, those of archived subjects last.
library;

import 'dart:async';
import 'dart:math';

import 'package:python_compat/lock.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_visual.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/draw_ledger.dart';
import 'package:tutor_server/src/draw_prompt.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/idle_wait.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/shader_check.dart';
import 'package:tutor_server/src/store.dart';

/// The subject that had cards before there were subjects.
const firstSubject = 'automation';

const _perCall = 6;
const _changed = 'the card changed meanwhile';
const Json _none = {'type': 'null'};
const Json _form = {
  'type': 'object',
  'properties': {
    'cards': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'id': {'type': 'string'},
          'side': {
            'type': 'string',
            'enum': ['front', 'back'],
          },
          'figure': {
            'anyOf': [figureSchema, _none],
          },
          'shader': {
            'anyOf': [shaderSchema, _none],
          },
        },
        'required': ['id', 'side', 'figure', 'shader'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['cards'],
  'additionalProperties': false,
};

/// The cards of one call: of one subject, all taught or none.
typedef DrawBatch = ({String subject, List<String> ids});

/// What a run takes.
class DrawOptions {
  /// All cards without a drawing, unless told otherwise.
  const new({
    this.subject,
    this.ids = const {},
    this.limit = 0,
    this.jobs = 3,
    this.withDrawn = false,
    this.onlyNew = false,
    this.isDry = false,
  });

  /// Only this subject.
  final String? subject;

  /// Only these cards, if any are named.
  final Set<String> ids;

  /// At most so many cards; 0 for all.
  final int limit;

  /// So many calls at once.
  final int jobs;

  /// Also the cards that have a drawing.
  final bool withDrawn;

  /// Only cards that no run asked for before.
  final bool onlyNew;

  /// Only tell what there is to draw.
  final bool isDry;
}

/// Draws cards.
class CardDrawer {
  /// Of [all]; [say] gets each line for the terminal, and [wait] ends when the
  /// server writes no reply.
  new(this.all, {required this.say, this.wait = untilIdle});

  /// The subjects.
  final Curriculum all;

  /// Gets the lines of the report.
  final void Function(String line) say;

  /// Runs before each write.
  final Future<void> Function(Curriculum all) wait;

  late final _asked = DrawLedger(all.subjects);

  /// The live cards of [subject] without a drawing, in teaching order.
  List<String> waiting(String subject, {bool withDrawn = false}) {
    final modules = all.subjects.plan(subject)?.modules ?? [];
    final place = {for (final (at, one) in modules.indexed) one.id: at};
    int placeOf(CardRecord card) => place[card.module] ?? place.length;
    final found =
        [
          for (final MapEntry(key: id, value: card)
              in all.subjects.cards(subject).entries)
            if (!card.isSuspended && (withDrawn || card.visual.isEmpty))
              (id, card),
        ]..sort((a, b) {
          final byModule = placeOf(a.$2).compareTo(placeOf(b.$2));
          if (byModule != 0) return byModule;
          final byOrder = a.$2.order.compareTo(b.$2.order);
          return byOrder != 0 ? byOrder : compareByCodePoint(a.$1, b.$1);
        });
    return [for (final (id, _) in found) id];
  }

  /// Each call to make, in order.
  List<DrawBatch> batches({String? subject, bool withDrawn = false}) {
    final live = all.subjects.subjects().toSet();
    final every = all.subjects.subjects(withArchived: true);
    if (subject != null && !every.contains(subject)) {
      throw RequestError(.badRequest, 'unknown subject ${reprOf(subject)}');
    }
    final fold = all.fold();
    final early = switch (Store(all.state.root).progress()['cards_done']) {
      final Json done => done.keys,
      _ => const <String>[],
    };
    // Live before archived, and in each the untaught before the taught.
    final groups = [for (var n = 0; n < 4; n++) <DrawBatch>[]];
    for (final one in subject == null ? every : [subject]) {
      final done = {...fold.taughtIds(one), if (one == firstSubject) ...early};
      final ids = waiting(one, withDrawn: withDrawn);
      for (final taught in [false, true]) {
        final part = [...ids.where((id) => done.contains(id) == taught)];
        groups[(live.contains(one) ? 0 : 2) + (taught ? 1 : 0)].addAll([
          for (var at = 0; at < part.length; at += _perCall)
            (
              subject: one,
              ids: part.sublist(at, min(at + _perCall, part.length)),
            ),
        ]);
      }
    }
    return [for (final group in groups) ...group];
  }

  Future<(Json, List<String>)> _judged(Json raw) async {
    final (found, wrong) = checkVisual(raw, warn: all.warn);
    if (found['shader'] case {'source': final String source}) {
      final error = await shaderError(source);
      if (error.isNotEmpty) {
        return (const <String, Object?>{}, ['the shader does not run: $error']);
      }
    }
    return (found, wrong);
  }

  static String _shown(String id, CardRecord card) => pythonJsonEncode({
    'id': id,
    for (final (name, text) in [
      ('front', card.front),
      ('back', card.back),
      ('code', card.code),
      ('mnemonic', card.mnemonic),
      ('excerpt', card.excerpt),
    ])
      if (text.isNotEmpty) name: text,
  }, ascii: false);

  /// One call: the good drawings, and why each other card has none.
  Future<(Map<String, Json>, Map<String, String>)> _ask(
    String about,
    Map<String, CardRecord> cards,
    Map<String, String> why,
  ) async {
    final answer = await all.models.draft(
      drawRules,
      [
        about,
        for (final MapEntry(key: id, value: card) in cards.entries)
          _shown(id, card),
        if (why.isNotEmpty) ...[
          'Your last drawings of these cards were refused; draw them anew:',
          for (final MapEntry(key: id, value: reason) in why.entries)
            '$id: $reason',
        ],
      ].join('\n'),
      _form,
    );
    final good = <String, Json>{};
    final bad = {
      for (final id in cards.keys) id: 'it was missing from your answer',
    };
    final said = answer['cards'];
    for (final raw in said is List<Object?> ? said : const <Object?>[]) {
      if (raw is! Json || !cards.containsKey(raw['id'])) continue;
      final id = raw['id']! as String;
      final (found, wrong) = await _judged(raw);
      if (found.isNotEmpty) {
        good[id] = found;
        bad.remove(id);
      } else if (bad.containsKey(id)) {
        bad[id] = wrong.join('; ');
      }
    }
    return (good, bad);
  }

  /// Draws and stores [batch]: the cards drawn, and why the others were not.
  Future<(List<String>, Map<String, String>)> draw(
    DrawBatch batch, {
    bool withDrawn = false,
  }) async {
    final (:subject, :ids) = batch;
    final was = all.subjects.cards(subject);
    final asked = {for (final id in ids) id: ?was[id]};
    final modules = all.subjects.plan(subject)?.modules ?? [];
    final titles = {for (final one in modules) one.id: one.title};
    final topics = {
      for (final card in asked.values) titles[card.module] ?? card.module,
    };
    final about =
        'Subject: ${all.subjects.needMeta(subject).title}. '
        'Topics: ${topics.join('; ')}. The cards:';
    final (good, first) = await _ask(about, asked, const {});
    var bad = first;
    if (bad.isNotEmpty) {
      final again = {for (final id in bad.keys) id: asked[id]!};
      final (more, still) = await _ask(about, again, bad);
      good.addAll(more);
      bad = still;
    }
    await wait(all);
    // From here nothing waits, so the server writes nothing in between; its
    // own writes until now are in the files.
    final now = all.subjects.cards(subject);
    for (final id in [...good.keys]) {
      final card = now[id];
      if (card != null &&
          card.rev == asked[id]!.rev &&
          (withDrawn || card.visual.isEmpty)) {
        continue;
      }
      bad[id] = _changed;
      good.remove(id);
    }
    if (good.isNotEmpty) CardEditor(all).draw(subject, good);
    _asked.note(subject, [
      ...good.keys,
      for (final MapEntry(key: id, value: why) in bad.entries)
        if (why != _changed) id,
    ]);
    return ([...good.keys], bad);
  }

  /// Draws [todo], [jobs] at a time, with a line for each in its order. A
  /// model that cannot be reached stops the run.
  Future<void> _drawAll(
    List<DrawBatch> todo,
    int jobs, {
    required bool withDrawn,
  }) async {
    final lines = [for (final _ in todo) Completer<String>()];
    for (final line in lines) {
      line.future.ignore();
    }
    var next = 0;
    var isStopped = false;
    Future<void> work() async {
      while (next < todo.length && !isStopped) {
        final at = next++;
        final batch = todo[at];
        try {
          final (drawn, bad) = await draw(batch, withDrawn: withDrawn);
          lines[at].complete(
            [
              '${batch.subject}: ${drawn.length} drawn, ${bad.length} not',
              for (final MapEntry(key: id, value: why) in bad.entries)
                '  $id: $why',
            ].join('\n'),
          );
        } on RequestError catch (error, trace) {
          if (error.code == .claudeUnavailable) {
            isStopped = true;
            lines[at].completeError(error, trace);
          } else {
            lines[at].complete(
              '${batch.subject}: failed: ${batch.ids.join(', ')}: '
              '${error.message}',
            );
          }
        } on Object catch (error, trace) {
          isStopped = true;
          lines[at].completeError(error, trace);
        }
      }
    }

    final workers = [for (var n = 0; n < max(jobs, 1); n++) work()].wait;
    try {
      for (final line in lines) {
        say(await line.future);
      }
    } finally {
      isStopped = true;
      await workers;
    }
  }

  static List<DrawBatch> _picked(
    List<DrawBatch> todo,
    DrawOptions options,
    Set<String> asked,
  ) {
    final out = <DrawBatch>[];
    var left = options.limit;
    for (final (:subject, :ids) in todo) {
      var kept = [
        for (final id in ids)
          if ((options.ids.isEmpty || options.ids.contains(id)) &&
              !asked.contains('$subject/$id'))
            id,
      ];
      if (options.limit > 0) {
        kept = [...kept.take(left)];
        left -= kept.length;
      }
      if (kept.isNotEmpty) out.add((subject: subject, ids: kept));
    }
    return out;
  }

  /// One run; gives the exit code, 0 when no card that it took is undrawn.
  Future<int> run(DrawOptions options) async {
    final every = batches(
      subject: options.subject,
      withDrawn: options.withDrawn,
    );
    final before = options.onlyNew ? _asked.asked() : const <String>{};
    final todo = _picked(every, options, before);
    final many = todo.fold(0, (sum, batch) => sum + batch.ids.length);
    if (options.isDry) {
      for (final batch in todo) {
        say('${batch.subject}: ${batch.ids.join(', ')}');
      }
      say('dry run, nothing written: $many to draw');
      return 0;
    }
    final subjects = {for (final batch in todo) batch.subject};
    final path = '${all.state.root.path}/draw-cards.lock';
    final held =
        FileLock.tryOf(path) ??
        (throw RequestError(.badRequest, 'another draw-cards run holds $path'));
    try {
      _asked.noteDrawn();
      if (todo.isEmpty) {
        say('no card to draw');
        return 0;
      }
      final saved = backUpCards(
        all,
        [...subjects]..sort(compareByCodePoint),
        'draw-cards',
      );
      say('backed up cards.json to ${saved.path}');
      await _drawAll(todo, options.jobs, withDrawn: options.withDrawn);
    } finally {
      held.release();
    }
    final left = subjects.fold(0, (sum, one) => sum + waiting(one).length);
    say('$many asked; $left without a drawing in these subjects');
    return left > 0 && !options.onlyNew ? 1 : 0;
  }
}
