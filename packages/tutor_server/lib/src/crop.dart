/// The part of a Commons picture that the tutor asks for after a look at it.
///
/// A kept picture is its number (`"1"`, shown whole) or that number with a
/// `crop` in percent. The app shows only that part; no picture is made anew.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// Left, top, right and bottom, as fractions of the picture.
typedef CropBox = List<double>;

/// The smallest side: a sliver is a misread number.
const _minSide = 0.1;

/// So much of both sides is the whole picture.
const _whole = 0.98;

/// What a reply may hold for a picture that is cut.
const Json cropSchema = {
  'type': 'object',
  'properties': {
    'picture': {'type': 'string'},
    'crop': {
      'type': 'array',
      'items': {'type': 'number'},
    },
  },
  'required': ['picture', 'crop'],
  'additionalProperties': false,
};

/// [raw] in units of [scale] as a box; null when the picture is shown whole.
///
/// That is for no box in the picture, for a sliver and for almost all of it.
CropBox? cropBox(Object? raw, double scale) {
  if (raw is! List<Object?> || raw.length != 4) return null;
  final sides = [for (final side in raw.whereType<num>()) side / scale];
  if (sides case [final left, final top, final right, final bottom]
      when 0 <= left &&
          left < right &&
          right <= 1 &&
          0 <= top &&
          top < bottom &&
          bottom <= 1) {
    final smallest = min(right - left, bottom - top);
    if (smallest < _minSide || smallest >= _whole) return null;
    return [for (final side in sides) double.parse(pythonFixed(side, 4))];
  }
  return null;
}

final _noDigit = RegExp(r'\P{Nd}', unicode: true);

/// The crops that the `images` of a picture check ask for, by picture number.
Map<String, CropBox> requestedCrops(Object? raw) {
  final found = <String, CropBox>{};
  for (final item in raw is List<Object?> ? raw : const <Object?>[]) {
    if (item is! Json || !item.containsKey('picture')) continue;
    final number = pythonStrOf(item['picture']).replaceAll(_noDigit, '');
    final part = cropBox(item['crop'], 100);
    if (number.isEmpty || part == null) continue;
    found.putIfAbsent(number, () => part);
  }
  return found;
}
