/// A card's `visual`: one drawing, a `figure` or a `shader`, on one side.
///
/// Stricter than the figure of a chat turn, which is drawn without its bad
/// items: a card is read for months, so one thing wrong refuses the drawing.
library;

import 'dart:convert';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';

const _sides = {'front', 'back'};

// Beside the card's own budget. A shader may be as long as in a chat.
const _maxFigure = 3000;
const _maxShader = 5000;

/// The bytes that [visual] takes in the card's JSON.
int visualSize(Json visual) =>
    utf8.encode(pythonJsonEncode(visual, ascii: false)).length;

/// The drawing to store (empty: none, or refused), and what was wrong with it.
(Json, List<String>) checkVisual(
  Object? raw, {
  required void Function(String) warn,
}) {
  if (!pythonTruthOf(raw)) return ({}, []);
  if (raw is! Json || !_sides.contains(raw['side'])) {
    return ({}, ['`side` must be front or back']);
  }
  final (drawn, bad) = checkFigure(raw['figure'], warn: warn);
  final coded = cleanShader(raw['shader'], warn: warn);
  if (bad.isNotEmpty) return ({}, bad);
  if ((drawn == null) == (coded == null)) {
    return ({}, ['a drawing needs one usable `figure` or `shader`']);
  }
  final found = {'side': raw['side'], 'figure': ?drawn, 'shader': ?coded};
  final most = drawn == null ? _maxShader : _maxFigure;
  final many = visualSize(found);
  return many > most
      ? ({}, ['the drawing takes $many bytes, at most $most: simpler'])
      : (found, []);
}

/// The drawing as the tutor reads it in its prompt; empty for none.
String visualSection(Json? visual) => visual == null || visual.isEmpty
    ? ''
    : "drawing (the learner sees it with the card's "
          "${textOr(visual['side'])}): "
          '${pythonJsonEncode(visual, ascii: false)}\n';
