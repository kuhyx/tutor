/// Whether a question of the drill fits one page of the phone.
///
/// The page shows the front of a card and two to four options, the backs of
/// other cards. Each card fits its own page, but four backs on one may not.
/// The estimate has the margin of `measureCard`, but counts math as it is
/// written, not as it is shown.
library;

import 'dart:math';

import 'package:tutor_core/src/card_rules.dart';

/// The row with the minutes of today, and the gap below it.
const int _header = 48 + 4;

const int _room = kPhoneHeight - kNavBar - 2 * kBodyPadY - _header;

/// The most that a question may take, in dp.
const int kQuestionBudget = _room * 85 ~/ 100;

/// The front: 24 dp text in a card that is 320 dp wide.
const _frontStyle = (31, 28);

const _frontPad = 12;

/// An option: 14 dp text, 288 dp wide.
const _optionStyle = (20, 38);

const _optionPad = 8;

/// A thumb needs so much.
const _optionLeast = 48;

const _optionGap = 8;

int _textHeight(String text, (int, int) style) =>
    wrappedLines(text, style.$2) * style.$1;

int _optionHeight(String text) =>
    _optionGap +
    max(_optionLeast, _textHeight(text, _optionStyle) + 2 * _optionPad);

/// The height of the question [front] with [options], in dp.
int questionHeight(String front, Iterable<String> options) => options.fold(
  _textHeight(front, _frontStyle) + 2 * _frontPad,
  (sum, option) => sum + _optionHeight(option),
);

/// Whether the question [front] with [options] fits one page.
bool questionFits(String front, Iterable<String> options) =>
    questionHeight(front, options) <= kQuestionBudget;
