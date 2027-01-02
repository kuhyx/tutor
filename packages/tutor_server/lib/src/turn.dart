/// One turn of the tutor: its text and the fields that code reads.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/asks.dart';
import 'package:tutor_server/src/card_edits.dart';
import 'package:tutor_server/src/choices.dart';
import 'package:tutor_server/src/crop.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn_schema.dart';

const _maxAlternatives = 3;

/// The questions that a message of the page asks: its own, then the check.
///
/// Old messages have no `questions`.
List<String> askedIn(Json message) => [
  if (message['questions'] case final List<Object?> own)
    ...own.map(pythonStrOf),
  if (message['check'] case {'question': final Object question}
      when pythonTruthOf(question))
    pythonStrOf(question),
];

/// The reply of the model does not fit [turnSchema].
class TurnError implements Exception {
  /// With what is wrong.
  const new(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => message;
}

/// The pictures that a turn asks for, each as its search terms, best first.
///
/// An old turn has one plain text for each picture.
List<List<String>> imageRequests(Object? raw) {
  final found = <List<String>>[];
  for (final item in raw is List<Object?> ? raw : const <Object?>[]) {
    final terms = switch (item) {
      {'terms': final terms} => terms,
      // A kept picture is its number, cut or not.
      {'picture': final picture} => [picture],
      Map() => const <Object?>[],
      _ => item,
    };
    final kept = [
      for (final term in terms is List<Object?> ? terms : [terms])
        if (pythonStrip(pythonStrOf(term)) case final text when text.isNotEmpty)
          text,
    ];
    if (kept.isNotEmpty) found.add([...kept.take(_maxAlternatives)]);
  }
  return found;
}

/// One turn, checked.
class TutorTurn {
  /// With the text [message].
  const new({
    required this.message,
    this.isLowEffort = false,
    this.questions = const [],
    this.choices = const [],
    this.check,
    this.checkResult,
    this.images = const [],
    this.crops = const {},
    this.diagram,
    this.shader,
    this.figure,
    this.mastered = const [],
    this.isCardDone = false,
    this.cardEdits = const [],
  });

  /// Reads the decoded reply [raw]; a [TurnError] says what is wrong with it.
  /// The choices come in a [random] order, and [warn] gets what is left out.
  factory read(
    Object? raw, {
    required Random random,
    required void Function(String) warn,
  }) {
    if (raw is! Json) throw const TurnError('turn must be a JSON object');
    final missing = [
      for (final key in requiredTurnFields)
        if (!raw.containsKey(key)) key,
    ];
    if (missing.isNotEmpty) {
      throw TurnError('turn is missing ${pythonStrOf(missing)}');
    }
    final message = raw['message'];
    if (message is! String || pythonStrip(message).isEmpty) {
      throw const TurnError('message must be a non-empty string');
    }
    final isLowEffort = raw['low_effort'];
    if (isLowEffort is! bool) {
      throw const TurnError('low_effort must be a boolean');
    }
    final asked = raw['questions'];
    if (asked is! List<Object?>) {
      throw const TurnError('questions must be a list');
    }
    final result = raw['check_result'];
    if (result != null && !(result is Json && result['passed'] is bool)) {
      throw const TurnError('check_result.passed must be a boolean');
    }
    final mastered = raw['concepts_mastered'];
    if (mastered is! List<Object?>) {
      throw const TurnError('concepts_mastered must be a list');
    }
    final (split, offered) = splitAsks([
      for (final question in asked) _clean(pythonStrOf(question)),
    ], raw['choices']);
    final (questions, choices) = pairChoices(split, offered, random);
    return TutorTurn(
      message: pythonStrip(_clean(message)),
      isLowEffort: isLowEffort,
      questions: questions,
      choices: choices,
      check: repairCheck(raw['check']),
      checkResult: result as Json?,
      images: imageRequests(raw['images']),
      crops: requestedCrops(raw['images']),
      diagram: raw['diagram'],
      shader: cleanShader(raw['shader'], warn: warn),
      figure: raw['figure'],
      mastered: [...mastered.map(pythonStrOf)],
      isCardDone: pythonTruthOf(raw['card_done']),
      cardEdits: parseCardEdits(raw['card_edits']),
    );
  }

  static String _clean(String text) => scrubWording(unescapeNewlines(text));

  /// What the tutor says.
  final String message;

  /// Whether the last answer of the learner was without effort.
  final bool isLowEffort;

  /// What the learner has to answer, each in its own box.
  final List<String> questions;

  /// For each of [questions] none or three answers.
  final List<List<String>> choices;

  /// The last, typed question of a card.
  final Json? check;

  /// Whether the answer to [check] passed.
  final Json? checkResult;

  /// The pictures that it wants, each as its search terms.
  final List<List<String>> images;

  /// In a picture check: the part to show, by picture number.
  final Map<String, CropBox> crops;

  /// A circuit to draw, as the model wrote it.
  final Object? diagram;

  /// A small program to draw with.
  final Json? shader;

  /// A figure, as the model wrote it.
  final Object? figure;

  /// The concepts that the learner knows now.
  final List<String> mastered;

  /// Whether the card is finished.
  final bool isCardDone;

  /// The changes of the deck that it asks for.
  final List<CardEdit> cardEdits;

  /// This turn as the end of its card: it asks nothing.
  TutorTurn asCardEnd() => TutorTurn(
    message: message,
    isLowEffort: isLowEffort,
    checkResult: checkResult,
    images: images,
    crops: crops,
    diagram: diagram,
    shader: shader,
    figure: figure,
    mastered: mastered,
    isCardDone: true,
    cardEdits: cardEdits,
  );

  /// The same without its diagram.
  TutorTurn withoutDiagram() => _with(isCardDone: isCardDone, keepsAsks: true);

  /// The same with the card finished and nothing left to answer.
  TutorTurn finished() =>
      _with(isCardDone: true, keepsAsks: false, diagram: diagram);

  /// The same with the card not finished.
  TutorTurn keptOpen() =>
      _with(isCardDone: false, keepsAsks: true, diagram: diagram);

  /// Only its grade, with [text] in the place of all that it says and shows.
  TutorTurn onlyGrade(String text) => TutorTurn(
    message: text,
    isLowEffort: isLowEffort,
    checkResult: checkResult,
    crops: crops,
    mastered: mastered,
  );

  /// As the transcript keeps it.
  Json get fields => {
    'message': message,
    'low_effort': isLowEffort,
    'questions': questions,
    'choices': choices,
    'check': check,
    'check_result': checkResult,
    'images': images,
    'crops': crops,
    'diagram': diagram,
    'shader': shader,
    'figure': figure,
    'concepts_mastered': mastered,
    'card_done': isCardDone,
    'card_edits': [for (final edit in cardEdits) edit.fields],
    'extras': const <String, Object?>{},
  };

  /// The choices for the questions that this picture check of [draft] has:
  /// its own, or those of the draft if it lost them all.
  List<List<String>> rewordedChoices(TutorTurn draft) =>
      questions.length == draft.questions.length &&
          choices.every((one) => one.isEmpty)
      ? draft.choices
      : choices;

  TutorTurn _with({
    required bool isCardDone,
    required bool keepsAsks,
    Object? diagram,
  }) => TutorTurn(
    message: message,
    isLowEffort: isLowEffort,
    questions: keepsAsks ? questions : const [],
    choices: keepsAsks ? choices : const [],
    check: keepsAsks ? check : null,
    checkResult: checkResult,
    images: images,
    crops: crops,
    diagram: diagram,
    shader: shader,
    figure: figure,
    mastered: mastered,
    isCardDone: isCardDone,
    cardEdits: cardEdits,
  );
}
