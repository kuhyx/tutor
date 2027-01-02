/// What the post-mortems of a subject taught, `lessons.json`, signed.
///
/// A `fix` is a gap that later cards must cover; a `keep` is the shape of a
/// card that worked. Whoever writes cards reads them each time. A file that is
/// missing or forged has no lessons.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/signed_doc.dart';
import 'package:tutor_server/src/store.dart';

const _kind = 'postmortem_lessons';
const _mostText = 6000;

final RegExp _name = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

/// Whether [name] can name a file of the post-mortem.
bool isPostmortemName(String name) => _name.hasMatch(name);

String _words(Object? value) => splitWords(textOr(value)).join(' ');

/// The lessons that the model gave, cleaned: a `keep` only for a card in
/// [kept].
Json cleanLessons(Object? raw, Set<String> kept) {
  List<Json> rows(String name, bool Function(Json row) isGood) => [
    if (raw is Json && pythonTruthOf(raw[name]))
      for (final row in raw[name]! as List<Object?>)
        if (row is Json && isGood(row)) row,
  ];
  return {
    'fix': [
      for (final row in rows('fix', (row) => pythonTruthOf(row['pattern'])))
        {'pattern': _words(row['pattern']), 'why': _words(row['why'])},
    ],
    'keep': [
      for (final row in rows('keep', (row) => kept.contains(row['card'])))
        {
          for (final name in const ['card', 'opening', 'toy'])
            name: _words(row[name]),
          'words': switch (row['words']) {
            final int count => count,
            _ => 0,
          },
          'why': _words(row['why']),
        },
    ],
  };
}

/// The lessons of all subjects.
class Lessons {
  /// In the folder [root] of the post-mortems.
  const new(this.root, this.docs);

  /// The folder of the post-mortems.
  final Directory root;

  /// Who reads and signs.
  final SignedDocs docs;

  File _file(String subject) => File('${root.path}/$subject/lessons.json');

  /// The lessons of each post-mortem of [subject], the oldest first.
  List<Json> of(String subject) {
    if (!isPostmortemName(subject)) return [];
    return switch (docs.read(_file(subject))) {
      {'kind': _kind, 'entries': final List<Object?> rows} => [
        ...rows.whereType<Json>(),
      ],
      _ => [],
    };
  }

  /// Adds [entry] (`unit`, `rev`, `fix`, `keep`); whether it was written.
  bool add(String subject, Json entry) => docs.write(_file(subject), {
    'kind': _kind,
    'subject': subject,
    'entries': [...of(subject), entry],
  });

  /// The lessons as a part of a prompt; empty without any.
  String text(String subject) {
    final lines = [
      for (final entry in of(subject)) ...[
        for (final row in _rows(entry['fix']))
          '- FIX (${_unit(entry)}): ${row['pattern']} (${row['why']})',
        for (final row in _rows(entry['keep'])) _kept(_unit(entry), row),
      ],
    ].join('\n');
    return String.fromCharCodes(
      lines.runes.skip(
        lengthOf(lines) > _mostText ? lengthOf(lines) - _mostText : 0,
      ),
    );
  }

  static String _unit(Json entry) =>
      entry.containsKey('unit') ? pythonStrOf(entry['unit']) : '?';

  static Iterable<Json> _rows(Object? raw) =>
      raw is List<Object?> ? raw.whereType<Json>() : const [];

  static String _kept(String unit, Json row) =>
      '- KEEP ($unit): open like ${reprOf(row['opening'])}, toy example '
      '${reprOf(row['toy'])}, about ${row['words']} words (${row['why']})';
}
