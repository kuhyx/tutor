/// The copy on the PC of the learning log: `log.jsonl`.
///
/// One event in a line, with the `dev` and the `eid` that it has online
/// (`log/{dev}/{eid}`). An event that is there already is not added again, so
/// the same ones may come twice. What comes from online is not trusted:
/// [cleanEvent] keeps what the contract knows.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/event_parts.dart';
import 'package:tutor_server/src/parsed_file.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// A subject and a card of it.
typedef CardRef = (String subject, String card);

const _reasonMost = 500;
const _reviewSources = {'drill', 'checkin'};

/// How a card was taught without Claude: read, with a free model, or with the
/// model of this PC.
const uncheckedSources = {'read', 'free', 'local'};
const _archive = 'subject_archive';
const _unarchive = 'subject_unarchive';
const _cardKinds = {
  'review', 'review_undo', 'flag', 'taught', 'untaught', //
  'unchecked', 'checked',
};

/// [raw] without what the contract does not know; null when it breaks it.
Json? cleanEvent(
  String dev,
  String eid,
  Object? raw, {
  required void Function(String) warn,
}) {
  if (raw is! Json || !isUlid(eid) || dev.isEmpty) return null;
  final kind = raw['k'];
  final at = raw['at'];
  final head = {'dev': dev, 'eid': eid, 'k': kind, 'at': at};
  try {
    return switch ((kind, at)) {
      (capLift || 'new_cap', final int at) when at > 0 => globalEvent(
        raw,
        head,
      ),
      (_archive || _unarchive, final int at) when at > 0 => subjectEvent(
        raw,
        head,
      ),
      (final String kind, final int at)
          when at > 0 && _cardKinds.contains(kind) =>
        _cardEvent(kind, raw, head),
      _ => throw const MalformedEvent('bad kind or time'),
    };
  } on MalformedEvent catch (error) {
    warn('dropped $kind $dev/$eid: $error');
    return null;
  }
}

Json _cardEvent(String kind, Json raw, Json head) {
  if ((raw['s'], raw['c']) case (final String subject, final String card)
      when isSlug(subject) && isSlug(card)) {
    return {
      ...head,
      's': subject,
      'c': card,
      ..._fieldsOf(kind, raw),
      // The word of the phone: no guard counts it.
      if ((kind == 'taught' || kind == 'checked') && raw['phone'] == true)
        'phone': true,
    };
  }
  throw const MalformedEvent('bad subject or card id');
}

Json _fieldsOf(String kind, Json raw) {
  switch (kind) {
    case 'review':
      final rating = raw['r'];
      if (rating is! int || rating < 1 || rating > 4) {
        throw MalformedEvent('rating ${reprOf(rating)}');
      }
      return {
        'r': rating,
        'rev': _revOf(raw),
        if (raw['dur_ms'] case final int took) 'dur_ms': took,
        if (_reviewSources.contains(raw['src'])) 'src': raw['src'],
      };
    case 'review_undo':
      final of = raw['of'];
      if (of is String && isUlid(of)) return {'of': of};
      throw MalformedEvent('of ${reprOf(of)}');
    case 'flag':
      final reason = raw['reason'];
      return {
        'rev': _revOf(raw),
        'reason': reason is String ? firstChars(reason, _reasonMost) : '',
      };
    case 'unchecked':
      final from = raw['src'];
      return {'src': uncheckedSources.contains(from) ? from : 'read'};
    case 'taught':
      return {if (raw['session'] case final String session) 'session': session};
    default:
      return {};
  }
}

int _revOf(Json raw) => switch (raw['rev']) {
  final int rev when rev != 0 => rev,
  _ => 1,
};

/// The events of a log, and a text for each one that is dropped.
typedef _Log = ({List<Json> events, List<String> dropped});

final _logFiles = ParsedFiles<_Log>((bytes) {
  final dropped = <String>[];
  return (
    events: [
      // Only these end a line: a reason may hold other line signs.
      for (final line in utf8.decode(bytes).split('\n'))
        if (pythonStrip(line).isNotEmpty)
          if (pythonJsonDecode(line) case final Json raw)
            if (_clean(raw, dropped.add) case final event?)
              // Every reader gets the same one.
              Map.unmodifiable(event),
    ],
    dropped: dropped,
  );
});

Json? _clean(Json raw, void Function(String) warn) =>
    cleanEvent(_text(raw, 'dev'), _text(raw, 'eid'), raw, warn: warn);

/// The log in the data folder.
class LearningLog {
  /// In [folder]; [warn] gets a text for each event that is dropped.
  new(Directory folder, {required this.warn})
    : file = File('${folder.path}/log.jsonl');

  /// The lines.
  final File file;

  /// Gets a text for each event that is dropped.
  final void Function(String) warn;

  /// Each stored event, in the order of the file.
  List<Json> read() {
    if (!file.existsSync()) return [];
    final (:events, :dropped) = _logFiles.read(file);
    dropped.forEach(warn);
    return [...events];
  }

  /// Adds those of [events] that are not there yet, and gives them.
  List<Json> append(Iterable<Json> events) {
    final seen = {for (final event in read()) (event['dev'], event['eid'])};
    final fresh = [
      for (final raw in events)
        if (_clean(raw, warn) case final event?
            when seen.add((event['dev'], event['eid'])))
          event,
    ];
    if (fresh.isNotEmpty) {
      file
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          [
            for (final event in fresh)
              '${pythonJsonEncode(event, ascii: false)}\n',
          ].join(),
          mode: FileMode.append,
          flush: true,
        );
    }
    return fresh;
  }

  /// Adds the events of one device as they are online, by their `eid`.
  List<Json> mirror(String dev, Json events) => append([
    for (final MapEntry(key: eid, value: raw) in events.entries)
      if (raw is Json) {...raw, 'dev': dev, 'eid': eid},
  ]);
}

String _text(Json raw, String key) =>
    raw.containsKey(key) ? pythonStrOf(raw[key]) : '';

/// Makes the events of this PC, each with an id of its own.
class EventMaker {
  /// For the device [dev].
  const new(this.dev, this.ids);

  /// This PC.
  final String dev;

  /// Makes the ids.
  final UlidGenerator ids;

  Json _of(String kind, CardRef ref, int at) => {
    'dev': dev,
    'eid': ids.next(at: at),
    'k': kind,
    's': ref.$1,
    'c': ref.$2,
    'at': at,
  };

  /// [subject] is hidden from now on; not [isHidden]: it is back.
  Json archive(String subject, int at, {bool isHidden = true}) => {
    'dev': dev,
    'eid': ids.next(at: at),
    'k': isHidden ? _archive : _unarchive,
    's': subject,
    'at': at,
  };

  /// That [ref] was taught, in [session] if it has a name.
  Json taught(CardRef ref, int at, {String session = ''}) => {
    ..._of('taught', ref, at),
    if (session.isNotEmpty) 'session': session,
  };

  /// That [ref] was not taught after all.
  Json untaught(CardRef ref, int at) => _of('untaught', ref, at);

  /// That Claude checked [ref].
  Json checked(CardRef ref, int at) => _of('checked', ref, at);

  /// That [ref] was taught without Claude, by one of [uncheckedSources].
  Json unchecked(CardRef ref, int at, String source) => {
    ..._of('unchecked', ref, at),
    'src': source,
  };

  /// An answer to [ref], [shown] and then given [at], in ms.
  Json review(
    CardRef ref, {
    required int rating,
    required int shown,
    required int at,
    required int rev,
  }) => {
    'dev': dev,
    'eid': ids.next(at: at),
    'k': 'review',
    's': ref.$1,
    'c': ref.$2,
    'r': rating,
    'at': at,
    'rev': rev,
    'dur_ms': max(0, at - shown),
  };
}

/// The subjects that are hidden: the last such event of each one counts.
Set<String> archivedSubjects(Iterable<Json> events) {
  final marks = [
    for (final event in events)
      if (event['k'] == _archive || event['k'] == _unarchive) event,
  ]..sort(byTime);
  final hidden = <String>{};
  for (final mark in marks) {
    final subject = mark['s']! as String;
    mark['k'] == _archive ? hidden.add(subject) : hidden.remove(subject);
  }
  return hidden;
}

/// The order of events: by time, then by id.
int byTime(Json one, Json other) {
  final order = (one['at']! as int).compareTo(other['at']! as int);
  return order != 0
      ? order
      : (one['eid']! as String).compareTo(other['eid']! as String);
}
