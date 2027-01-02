/// A session on one module: the learn button of the lock.
///
/// The live or the open session goes on when its card is one of the module that
/// he was not taught. Else the pick says which card is next, or why there is
/// none.
library;

import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

bool _isUntaughtIn(SubjectSource source, String card, String module) =>
    source.curriculum.subjects.cards(source.subject)[card]?.module == module &&
    !source.done().containsKey(card);

Future<bool> _isReused(
  Engine engine,
  SubjectSource source,
  String module,
) async {
  final live = engine.live;
  if (live != null && live.source.subject == source.subject) {
    return _isUntaughtIn(source, live.card.id, module);
  }
  final found = engine.openIn(source);
  if (found == null) return false;
  final replay = SessionReplay.of(found, warn: engine.all.warn);
  if (replay == null ||
      !_isUntaughtIn(source, replay.conversation.cardId, module)) {
    return false;
  }
  await engine.resume(found);
  return true;
}

/// Teaches [module] of [subject] and gives the session.
Future<Json> startModule(
  Engine engine,
  String module, {
  required String? subject,
  required String? card,
  required Device device,
}) async {
  if (subject == null || card != null) {
    throw bad('a module start names its subject and no card');
  }
  final source = sourceFor(engine.store, engine.all, engine.repo, subject);
  if (source is! SubjectSource) {
    throw RequestError(.noCardLeft, '$subject has no modules');
  }
  if (!await _isReused(engine, source, module)) {
    final next = source.pick(null, module: module);
    await engine.start(card: next.id, subject: subject, device: device);
  }
  return {'session': engine.live?.talk.sessionId ?? ''};
}
