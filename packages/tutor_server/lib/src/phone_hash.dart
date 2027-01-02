/// The hashes that both sides compare: what the phone last got from this PC.
///
/// The phone sends the hash of it as `base` with each plan and card that it
/// changed. This PC hashes its own copy in the same way, and so sees whether
/// that moved in the meantime.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// What each device works out for itself from the same log of events.
const _derived = {
  'status', 'recall', 'cards', 'waiting', 'error', 'error_kind', //
  'pregenerated', 'teachable',
};

/// The sha256 of [value]; both sides hash the same JSON text.
String baseHash(Object? value) => sha256
    .convert(
      utf8.encode(
        pythonJsonEncode(value, sortKeys: true, compact: true, ascii: false),
      ),
    )
    .toString();

/// The hash of what is not there.
final String hashOfNone = baseHash(null);

/// [value] without the nulls and the empty lists and maps, which the database
/// does not keep.
Object? _bare(Object? value) => switch (value) {
  final List<Object?> all => [...all.map(_bare)],
  final Json all => {
    for (final MapEntry(:key, :value) in all.entries)
      if (_bare(value) case final Object kept when !_isEmpty(kept)) key: kept,
  },
  _ => value,
};

bool _isEmpty(Object value) =>
    (value is List && value.isEmpty) || (value is Map && value.isEmpty);

/// The hash of [plan] without its rev and what a device derives.
String planHash(Plan? plan) {
  if (plan == null) return hashOfNone;
  final json = planJson(plan)..remove('rev');
  return baseHash(
    _bare({
      ...json,
      'modules': [
        for (final module in plan.modules)
          module.toJson()..removeWhere((key, _) => _derived.contains(key)),
      ],
    }),
  );
}

/// The hash of [card] without its rev and what is not set.
String cardHash(CardRecord? card) =>
    card == null ? hashOfNone : baseHash(_bare(card.toJson()..remove('rev')));
