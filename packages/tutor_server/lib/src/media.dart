/// The pictures and diagrams of one turn.
///
/// The model asks for pictures while it writes blind. What is found is shown to
/// it, and only text that it wrote after that goes out with them. A message
/// that ends without a picture never speaks of one.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/choices.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/crop.dart';
import 'package:tutor_server/src/diagram.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/images.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/picture_guard.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/turn_prompt.dart';

const _patience = Duration(seconds: 30);

/// The live session that the pictures belong to.
typedef Talk = ({TutorSession session, Conversation talk, Store store});

String _keyOf(Json image) => textOr(
  pythonTruthOf(image['page_url']) ? image['page_url'] : image['file'],
);

Object? _ownQuestion(TutorTurn turn) => turn.check?['question'];

/// The message of the page for [turn], without its pictures.
Json pageMessage(TutorTurn turn) {
  // The check has a box of its own.
  final (questions, choices) = questionBoxes(
    turn.questions,
    turn.choices,
    _ownQuestion(turn),
  );
  return {
    'role': 'tutor',
    'text': turn.message,
    'questions': questions,
    'choices': choices,
    'low_effort': turn.isLowEffort,
    'check': turn.check,
    'check_result': turn.checkResult,
    'images': <Object?>[],
    'diagrams': <Object?>[],
    if (turn.shader != null) 'shader': turn.shader,
  };
}

/// Draws and finds what the turns show.
class Media {
  /// With [images] and [diagrams]; [warn] gets what went wrong.
  const new({required this.images, required this.diagrams, required this.warn});

  /// The pictures.
  final Images images;

  /// The circuits.
  final Diagrams diagrams;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// Puts on [message] what [turn] shows, and guards its text.
  Future<void> attach(Talk live, TutorTurn turn, Json message) async {
    final notes = live.talk.notes;
    if (turn.diagram case final spec?) {
      try {
        message['diagrams'] = diagrams.render(spec);
        message['diagram_title'] = (spec as Json)['title'] ?? '';
      } on DiagramError catch (error) {
        warn('diagram rejected: $error');
        notes.add('diagram rejected: $error');
      }
    }
    final (figure, wrong) = checkFigure(turn.figure, warn: warn);
    if (figure != null) message['figure'] = figure;
    notes.addAll(wrong.map((why) => 'figure: $why'));
    final found = await _find(live.talk, turn);
    if (found.isNotEmpty) await _check(live, turn, found, message);
    final isLost = pythonTruthOf(turn.figure) && figure == null;
    final hasPicture = (message['images']! as List<Object?>).isNotEmpty;
    if (isLost || (turn.images.isNotEmpty && !hasPicture)) {
      _guard(live, message, isLost: isLost, hasPicture: hasPicture);
    }
  }

  void _guard(
    Talk live,
    Json message, {
    required bool isLost,
    required bool hasPicture,
  }) {
    String guard(String text) => guardUnseen(
      text,
      hasDiagram:
          (message['diagrams']! as List<Object?>).isNotEmpty ||
          message.containsKey('figure'),
      hasPicture: hasPicture,
      isFigureMissing: isLost,
    );
    final draft = message['text']! as String;
    final questions = message['questions']! as List<String>;
    final sent = guard(draft);
    final asked = [...questions.map(guard)];
    if (sent == draft &&
        questions.indexed.every((one) => asked[one.$1] == one.$2)) {
      return;
    }
    warn('message mentioned a picture none was shown with; edited');
    message['text'] = sent;
    message['questions'] = asked;
    live.talk.notes.add(
      'no picture was shown with your last message, but it mentioned one; '
      'the app removed those sentences before the learner saw it',
    );
    live.store.log(live.talk.sessionId, {
      'type': 'picture_guard',
      'draft': draft,
      'sent': sent,
      'questions': asked,
    });
  }

  Future<CommonsImage?> _fetch(String term, List<String> notes) async {
    void failed(Object error) {
      warn('image search ${reprOf(term)} failed: $error');
      notes.add('image search ${reprOf(term)} failed: $error');
    }

    try {
      final image = await images.find(term).timeout(_patience);
      if (image == null) {
        notes.add('image search ${reprOf(term)} found nothing');
      }
      return image;
    } on IOException catch (error) {
      failed(error);
    } on TimeoutException catch (error) {
      failed(error);
    } on FormatException catch (error) {
      failed(error);
    }
    return null;
  }

  /// The new pictures for each request that has any; all are got at once.
  Future<List<List<CommonsImage>>> _find(
    Conversation talk,
    TutorTurn turn,
  ) async {
    final shown = {
      for (final message in talk.messages)
        for (final image in message['images'] as List<Object?>? ?? const [])
          _keyOf(image! as Json),
    };
    final found = await Future.wait([
      for (final request in turn.images)
        Future.wait(request.map((term) => _fetch(term, talk.notes))),
    ]);
    final groups = <List<CommonsImage>>[];
    for (final (at, request) in turn.images.indexed) {
      final group = <CommonsImage>[];
      for (final (which, term) in request.indexed) {
        final image = found[at][which];
        if (image == null) continue;
        if (shown.add(_keyOf(image.json))) {
          group.add(image);
        } else {
          talk.notes.add(
            'image for ${reprOf(term)} not repeated: ${reprOf(image.title)} '
            'was already shown; refer back to it',
          );
        }
      }
      if (group.isNotEmpty) groups.add(group);
    }
    return groups;
  }

  List<Json> _offer(List<List<CommonsImage>> groups) {
    final (head, ask) = pictureCheck([
      for (final (at, group) in groups.indexed)
        for (final image in group)
          [
            'request ${at + 1}',
            'search term ${reprOf(image.term)}',
            'file ${reprOf(image.title)}',
          ].join(', '),
    ]);
    Json text(String said) => {'type': 'text', 'text': said};
    return [
      text(head),
      for (final (at, image) in groups.expand((group) => group).indexed) ...[
        text('picture ${at + 1}:'),
        images.block(image),
      ],
      text(ask),
    ];
  }

  /// Shows the model what was found. Of each request the first picture that it
  /// keeps goes out. The draft was written blind, so after a failure it goes
  /// out without any.
  Future<void> _check(
    Talk live,
    TutorTurn turn,
    List<List<CommonsImage>> found,
    Json message,
  ) async {
    final (:session, :talk, :store) = live;
    final watch = Stopwatch()..start();
    void failed(Object error) {
      warn('image check failed, no pictures shown: $error');
      talk.notes.add(
        'image check failed ($error); no pictures were shown and your '
        'message went out as drafted',
      );
      store.log(talk.sessionId, {'type': 'image_check', 'error': '$error'});
    }

    final TutorTurn checked;
    final Reply reply;
    try {
      (checked, reply) = await session.ask(_offer(found));
    } on SessionError catch (error) {
      return failed(error);
    } on ClaudeUnavailable catch (error) {
      return failed(error);
    } on IOException catch (error) {
      return failed(error);
    } on TimeoutException catch (error) {
      return failed(error);
    }
    final keep = {
      for (final request in checked.images)
        for (final said in request) said.replaceAll(RegExp('[^0-9]'), ''),
    };
    final kept = <(CommonsImage, CropBox?)>[];
    var number = 0;
    for (final group in found) {
      final first = number + 1;
      number += group.length;
      final at = [
        for (var one = first; one <= number; one++)
          if (keep.contains('$one')) one,
      ].firstOrNull;
      if (at != null) kept.add((group[at - first], checked.crops['$at']));
    }
    message['text'] = checked.message;
    message['images'] = [
      for (final (image, crop) in kept) {...image.json, 'crop': ?crop},
    ];
    if (kept.isNotEmpty && checked.questions.isNotEmpty) {
      final (questions, choices) = questionBoxes(
        checked.questions,
        checked.rewordedChoices(turn),
        _ownQuestion(turn),
      );
      message['questions'] = questions;
      message['choices'] = choices;
    }
    final shown = {for (final (image, _) in kept) image};
    final cropped = {
      for (final (image, crop) in kept)
        if (crop != null) image.title,
    };
    final offered = [...found.expand((group) => group)];
    for (final image in offered) {
      final verdict = cropped.contains(image.title)
          ? 'shown cropped as you asked'
          : shown.contains(image)
          ? 'shown'
          : 'dropped after you looked at it';
      talk.notes.add(
        'image $verdict for ${reprOf(image.term)}: ${image.title}',
      );
    }
    store.log(talk.sessionId, {
      'type': 'image_check',
      'draft': turn.message,
      'offered': [for (final image in offered) image.title],
      'kept': [for (final (image, _) in kept) image.title],
      'cropped': [...cropped]..sort(compareByCodePoint),
      'seconds': max(0, watch.elapsedMilliseconds ~/ 100) / 10,
      'session_cost_usd': reply.cost,
    });
  }
}
