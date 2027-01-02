/// Reads the Anki collection that the sync server of anki-guard holds open.
///
/// It is never opened here: the database and its log (`-wal`) are copied, and
/// SQLite reads the copy. A copy counts only if neither file changed meanwhile.
library;

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:tutor_core/tutor_core.dart' show casefold;

/// The collection is missing, or no whole copy of it could be read.
class AnkiError implements Exception {
  /// [message] says what is wrong.
  const new(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => message;
}

/// One answer of the user, and the milliseconds it took.
typedef AnkiReview = ({int id, int spentMs});

/// Cards of this deck and of those in it are LeetCode work, which never counts
/// for the tutor (kuhy, 2026-11-27).
const leetcodeDeck = 'LeetCode';

const _tries = 5;
const _pause = Duration(milliseconds: 50);

/// An answer, unless it is an entry of Anki itself: a card moved by hand (4) or
/// planned anew (5).
const _reviewsSince =
    'SELECT id, time FROM revlog WHERE id >= ? AND type NOT IN (4, 5) '
    'AND cid NOT IN (SELECT id FROM cards WHERE did IN '
    '(SELECT id FROM decks WHERE name = ? OR name LIKE ?)) ORDER BY id';

/// The collection of the phone on this PC.
class AnkiCollection {
  /// The one in [file]; [warn] hears of each copy that failed.
  const new(this.file, {required this.warn});

  /// The live one: `TUTOR_ANKI_COLLECTION` of [env], else that of the sync
  /// server.
  factory ofUser(
    Map<String, String> env, {
    required void Function(String) warn,
  }) {
    final own = env['TUTOR_ANKI_COLLECTION'] ?? '';
    const live = '.local/share/anki_guard/syncserver/kuhy/collection.anki2';
    return AnkiCollection(
      File(own.isEmpty ? '${env['HOME']}/$live' : own),
      warn: warn,
    );
  }

  /// The database.
  final File file;

  /// Hears of each copy that failed.
  final void Function(String) warn;

  /// What SQLite has not yet moved into the database.
  File get log => File('${file.path}-wal');

  /// Changes with each write.
  String get mark => [
    for (final part in [file.statSync(), log.statSync()])
      if (part.type == FileSystemEntityType.notFound)
        'none'
      else
        '${part.size} ${part.modified.microsecondsSinceEpoch}',
  ].join(', ');

  /// When it last changed, in seconds; null while there is none.
  double? get lastSync {
    final times = [
      for (final part in [file.statSync(), log.statSync()])
        if (part.type != FileSystemEntityType.notFound)
          part.modified.microsecondsSinceEpoch / 1e6,
    ];
    return times.isEmpty ? null : times.reduce((a, b) => a > b ? a : b);
  }

  /// The answers from [since] on, in seconds, oldest first.
  ///
  /// Throws an [AnkiError].
  Future<List<AnkiReview>> reviews(double since) async {
    final folder = Directory.systemTemp.createTempSync('tutor-anki-');
    try {
      final copy = AnkiCollection(
        File('${folder.path}/collection.anki2'),
        warn: warn,
      );
      for (var left = _tries; !await _copyTo(copy); left--) {
        if (left == 1) {
          throw AnkiError('no whole copy of ${file.path} after $_tries tries');
        }
        await Future<void>.delayed(_pause);
      }
      return copy._read(since);
    } finally {
      folder.deleteSync(recursive: true);
    }
  }

  Future<bool> _copyTo(AnkiCollection copy) async {
    final before = mark;
    if (!file.existsSync()) {
      throw AnkiError('no Anki collection at ${file.path}: did a phone sync?');
    }
    try {
      if (copy.log.existsSync()) copy.log.deleteSync();
      await file.copy(copy.file.path);
      if (log.existsSync()) await log.copy(copy.log.path);
    } on PathNotFoundException catch (error) {
      warn('the Anki collection moved under the copy: $error');
      return false;
    } on FileSystemException catch (error) {
      throw AnkiError('cannot copy ${file.path}: $error');
    }
    return mark == before && copy._isWhole;
  }

  bool get _isWhole {
    try {
      return _open(
            (db) => db.select('PRAGMA quick_check').first.values.first,
          ) ==
          'ok';
    } on SqliteException catch (error) {
      warn('a copy of the Anki collection is unreadable: $error');
      return false;
    }
  }

  List<AnkiReview> _read(double since) {
    try {
      return _open(
        (db) => [
          for (final row in db.select(_reviewsSince, [
            (since * 1000).truncate(),
            leetcodeDeck,
            '$leetcodeDeck\u001f%',
          ]))
            (id: row['id'] as int, spentMs: row['time'] as int),
        ],
      );
    } on SqliteException catch (error) {
      throw AnkiError('${file.path} is no Anki collection: $error');
    }
  }

  /// With the order that Anki adds: the indexes of a collection need it.
  T _open<T>(T Function(Database) body) {
    final db = sqlite3.open(file.path);
    try {
      db.createCollation(name: 'unicase', function: unicase);
      return body(db);
    } finally {
      db.close();
    }
  }
}

/// The order of Anki for names: capitals count as small letters.
int unicase(String? left, String? right) =>
    casefold(left ?? '').compareTo(casefold(right ?? ''));
