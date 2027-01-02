/// The requests of the chat about one LeetCode problem, behind the `?` of
/// leetcode-guard.
///
/// He says what was unclear; the tutor answers and adds a few cards to the
/// module of the problem. That is all: the new cards are not taught yet, so the
/// module is no longer done, and that sends the guard back to the theory.
///
/// The source of such a card is an address below [reworkHost] with a hash of
/// its front, one for each card, as a page that is kept is never replaced. Its
/// text is a line made of the card. The mark of the card says
/// `rework:{slug}`, and which local model wrote it in an outage of Claude.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/practice/practice_turn.dart' show talkOf;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';

const _mostCards = 5;
// The excerpt of a card is one sentence, so its page is one too.
final RegExp _stop = pythonRegExp(r'[.!?](?=\s)');
const _rules =
    "You are kuhy's tutor in a rework chat. He just solved, or tried, a "
    'LeetCode problem and says what was unclear about it. Find the gap in '
    'the theory behind his words and his history on the problem; answer in a '
    'few short paragraphs of markdown, and never write a full solution. '
    'cards: 0-5 new flashcards that close that gap, for the module named '
    'below: front a question of at most 25 words, back one sentence of at '
    'most 30 words. Only cards the module does not already hold; none while '
    'you still need to ask him what he meant.';
const _form = <String, Object?>{
  'type': 'object',
  'properties': {
    'reply_md': textForm,
    'cards': {
      'type': 'array',
      'maxItems': _mostCards,
      'items': {
        'type': 'object',
        'properties': {'front': textForm, 'back': textForm},
        'required': ['front', 'back'],
      },
    },
  },
  'required': ['reply_md', 'cards'],
};

/// Serves `rework_open` and `rework_turn`.
const Map<String, RequestHandler> reworkHandlers = {
  'rework_open': _open,
  'rework_turn': _turn,
};

Never _refuse(String why) => throw RequestError(.badRequest, why);

String _hash(String text, int length) =>
    '${sha256.convert(utf8.encode(text))}'.substring(0, length);

StateFiles _chats(RequestContext context) => StateFiles(
  Directory('${context.engine.store.root.path}/rework_sessions'),
  warn: (line) => context.parts.log('WARNING', line),
);

int _ms(RequestContext context) => (context.parts.now() * 1000).truncate();

Module _target(Curriculum all, String subject, String id) {
  if (!gatedSubjects.contains(subject)) {
    _refuse('$subject is not a LeetCode subject');
  }
  return all.subjects.plan(subject)?.module(id) ??
      _refuse('$subject has no module ${pythonReprOf(id)}');
}

Future<Json> _open(RequestContext context) async {
  final body = context.body;
  final (subject, id, slug) = (
    body['subject']! as String,
    body['module']! as String,
    body['slug']! as String,
  );
  final module = _target(context.engine.all, subject, id);
  final chats = _chats(context);
  // One chat for each problem, so opening it again goes on with it.
  final chat = _hash('$subject/$id/$slug', 12);
  var state = chats.read(chat);
  if (state == null) {
    state = {
      'subject': subject,
      'module': id,
      'slug': slug,
      'thread': <Object?>[],
      'cards': <Object?>[],
      'created_ms': _ms(context),
    };
    chats.write(chat, state, _ms(context));
  }
  final history = context.engine.rework.of(slug);
  return {
    'rework_id': chat,
    'subject': subject,
    'module': id,
    'module_title': module.title,
    'slug': slug,
    'thread': state['thread'],
    'cards': state['cards'],
    'history': {
      'submissions': history.submissions,
      'days': history.days,
      'sessions': history.sessions,
    },
  };
}

Future<Json> _turn(RequestContext context) async {
  final (all, chats) = (context.engine.all, _chats(context));
  final (id, text) = (
    context.body['rework_id']! as String,
    context.body['text']! as String,
  );
  Json need() =>
      chats.read(id) ?? _refuse('unknown rework chat ${pythonReprOf(id)}');
  final asked = need();
  final (subject, slug) = (
    asked['subject']! as String,
    asked['slug']! as String,
  );
  final module = _target(all, subject, asked['module']! as String);
  final held = [
    for (final card in all.subjects.cards(subject).values)
      if (card.module == module.id && !card.isSuspended) card.front,
  ];
  final (raw, local) = await all.models.orLocal(
    _rules,
    [
      'Problem: $slug',
      'Module: ${module.title}. ${module.summary}',
      'Cards the module holds:\n- ${held.join('\n- ')}',
      "kuhy's history on the problem:\n${context.engine.rework.of(slug).text}",
      'Conversation so far:\n${talkOf(asked['thread']! as List<Object?>)}',
      'kuhy: $text',
    ].join('\n\n'),
    _form,
  );
  final reply = textOr(raw['reply_md']);
  final origin = 'rework:$slug${local == null ? '' : ' ($local)'}';
  final (added, refused) = await _add(context, (
    subject: subject,
    module: module.id,
    slug: slug,
    origin: origin,
  ), objectsIn(raw['cards']));
  final state = need();
  state['thread'] = [
    ...state['thread']! as List<Object?>,
    {'mine': true, 'md': text},
    {'mine': false, 'md': reply},
  ];
  final cards = state['cards'] = [
    ...state['cards']! as List<Object?>,
    ...added,
  ];
  chats.write(id, state, _ms(context));
  return {
    'reply_md': reply,
    'cards': added,
    'refused': refused,
    'added': cards.length,
  };
}

/// Adds the [wanted] cards that the subject does not have: those that it
/// added, and those that were refused.
Future<(List<Json>, List<Json>)> _add(
  RequestContext context,
  ({String subject, String module, String slug, String origin}) to,
  List<Json> wanted,
) async {
  final all = context.engine.all;
  final have = {
    for (final card in all.subjects.cards(to.subject).values)
      plainOf(card.front),
  };
  final (added, refused) = (<Json>[], <Json>[]);
  for (final raw in wanted.take(_mostCards)) {
    final front = pythonStrip(textOr(raw['front']));
    final back = pythonStrip(textOr(raw['back']));
    if (front.isEmpty || back.isEmpty || !have.add(plainOf(front))) continue;
    final url = '$reworkHost/${to.slug}/${_hash(front, 8)}';
    all.sources.seedText(
      url,
      'Rework of ${to.slug}: $front $back'.replaceAll(_stop, ';'),
    );
    try {
      final (id, _) = await CardEditor(all).add(
        to.subject,
        CardDraft(
          topic: to.module,
          front: front,
          back: back,
          source: url,
          quote: '$front $back',
          isBuilt: true,
          origin: to.origin,
        ),
      );
      added.add({'id': id, 'front': front, 'back': back});
    } on RequestError catch (error) {
      context.parts.log(
        'WARNING',
        'rework card ${pythonReprOf(front)} refused: ${error.message}',
      );
      refused.add({'front': front, 'reason': error.message});
    }
  }
  return (added, refused);
}
