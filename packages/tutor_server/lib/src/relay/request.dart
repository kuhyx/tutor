/// The requests of the phone and the page, and what makes one valid.
///
/// Nothing of them is trusted: an id is checked before a path is made of it,
/// the sizes are bounded, and a field that the kind does not have is dropped.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/read_mode.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/relay/drill_fields.dart';
import 'package:tutor_server/src/relay/field_checks.dart';
import 'package:tutor_server/src/relay/focus_fields.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

const _maxBytes = 40000;
const _maxText = 2000;
final _deviceId = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

/// Whether [text] is the id of a device.
bool isDeviceId(String text) => _deviceId.hasMatch(text);

/// Which queue serves a request.
enum Lane {
  /// The lesson, in order.
  chat,

  /// Plans and cards, which take minutes.
  build,
}

Object? _session(Object? value) =>
    value is String && isSessionId(value) ? value : refuseField();

Object? _deviceName(Object? value) => Device.of(value).name;

/// A drawing; empty clears it and null keeps it.
Object? _drawing(Object? value) =>
    value == null || value == '' || value is Json ? value : refuseField();

Object? _moduleIds(Object? value) =>
    value == 'all' || (value is List && value.isNotEmpty)
    ? (value == 'all' ? value : listOf(slugField, 48)(value))
    : refuseField();

/// Only the shape; the plan checks the modules.
Object? _modules(Object? value) =>
    value is List && value.every((one) => one is Json) ? value : refuseField();

final FieldCheck _cardText = anyTextUpTo(_maxText);
final Map<String, FieldCheck> _subjectOnly = {'subject': slugField};
final Map<String, FieldCheck> _cardOnly = {..._subjectOnly, 'card': slugField};
final Map<String, FieldCheck> _plan = {
  ..._subjectOnly,
  'plan_rev': wholeFrom(0),
};

final Map<String, Map<String, FieldCheck>> _building = {
  'subject_new': {'text': textUpTo(_maxText)},
  'plan_revise': {..._plan, 'comment': textUpTo(_maxText)},
  'plan_edit': {..._plan, 'modules': _modules},
  'plan_approve': _plan,
  'subject_finish': {
    ..._subjectOnly,
    'choice': oneOf({'go_deeper', 'review_only'}),
  },
  'module_pregenerate': {..._subjectOnly, 'modules': _moduleIds},
  'card_edit': {
    ..._subjectOnly,
    'card': optionalSlug,
    'module': slugField,
    'front': _cardText,
    'back': _cardText,
    'source': _cardText,
    'excerpt': _cardText,
    'requires': listOf(slugField, 48),
    // Null keeps these three and empty clears them.
    'mnemonic': optional(_cardText),
    'code': optional(_cardText),
    'visual': _drawing,
  },
  'card_restore': _cardOnly,
  'card_remove': _cardOnly,
  'subject_archive': _subjectOnly,
  'subject_unarchive': _subjectOnly,
};

final Map<String, Map<String, FieldCheck>> _talking = {
  'session_start': {
    'subject': optionalSlug,
    'card': optionalSlug,
    'module': optionalSlug,
    'resume': optionalFlag,
    'device': _deviceName,
    // Of an old app; nothing reads it.
    'lift_cap': optionalFlag,
    'struggle': optionalFlag,
    // With the free model while Claude is out.
    'free': optionalFlag,
  },
  'session_resume': {'session': _session, 'device': _deviceName},
  'message': {
    'session': _session,
    'text': textUpTo(8000),
    'device': _deviceName,
  },
  'next': {'session': _session, 'device': _deviceName},
  'stop': {'session': _session},
  'follow_up_open': {'session': _session},
  'card_done': {'subject': optionalSlug, 'card': slugField, 'done': flag},
  'drill_next': {'subject': optionalSlug},
  'drill_answer': {'prompt_id': ulidField, 'choice': wholeFrom(0)},
  'anki_status': {},
  'plan_today': {},
  'plan_step_done': {'id': matching('[a-z0-9_-]{1,32}')},
  'read_next': {'subject': optionalSlug},
  'read_rate': {
    'prompt_id': ulidField,
    'rating': oneOf({gotItRating, againRating}),
  },
  ...focusFields,
  ...drillFields,
};

/// The lane and the fields of each kind of request.
final Map<String, (Lane, Map<String, FieldCheck>)> requestKinds = {
  for (final MapEntry(:key, :value) in _building.entries) key: (.build, value),
  for (final MapEntry(:key, :value) in _talking.entries) key: (.chat, value),
};

/// One valid request. Its times are in ms: [created] by the clock of the
/// database, [sentAt] by that of the device.
class Request {
  const new _({
    required this.rid,
    required this.kind,
    required this.lane,
    required this.device,
    required this.created,
    required this.sentAt,
    required this.body,
  });

  /// The request that is stored under [rid]; a [RequestError] for a bad one.
  /// Whoever asks has checked [rid] itself.
  factory of(String rid, Object? stored) {
    if (_problemOf(stored) case final why?) throw bad(why);
    final given = stored! as Json;
    final kind = given['kind']! as String;
    final (lane, fields) = requestKinds[kind]!;
    return Request._(
      rid: rid,
      kind: kind,
      lane: lane,
      device: given['dev']! as String,
      created: given['created']! as int,
      sentAt: given['sent_at'] as int?,
      body: _bodyOf(kind, fields, fieldsOf(given['body'])),
    );
  }

  /// Its id.
  final String rid;

  /// What is asked.
  final String kind;

  /// Who serves it.
  final Lane lane;

  /// The id of the device that sent it.
  final String device;

  /// When the database had it.
  final int created;

  /// When he pressed the button, if the device says so.
  final int? sentAt;

  /// The checked fields.
  final Json body;
}

Json _bodyOf(String kind, Map<String, FieldCheck> fields, Json given) {
  final body = <String, Object?>{};
  for (final MapEntry(key: name, value: check) in fields.entries) {
    try {
      body[name] = check(given[name]);
    } on FormatException {
      throw bad("$kind: field '$name' is missing or invalid");
    }
  }
  return body;
}

bool _isTime(Object? value) => value is int && value >= 0;

String? _problemOf(Object? stored) {
  if (stored is! Json) return 'request is not an object';
  if (pythonJsonEncode(stored).length > _maxBytes) return 'request too large';
  final kind = stored['kind'];
  if (!requestKinds.containsKey(kind)) {
    final said = String.fromCharCodes(pythonStrOf(kind).runes.take(40));
    return 'unknown request kind ${pythonReprOf(said)}';
  }
  final device = stored['dev'];
  if (device is! String || !isDeviceId(device)) return 'bad device id';
  final sent = stored['sent_at'];
  return _isTime(stored['created']) && (sent == null || _isTime(sent))
      ? null
      : 'bad created/sent_at time';
}
