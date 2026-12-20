/// Widget-test helpers for the composer: the live session with the
/// 3-question tutor message as its latest turn.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/session/answers.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/ui/session/composer_parts.dart';
import 'package:tutor/ui/session/session_screen.dart';
import 'package:tutor/util/device.dart';

import '../../tool/fixture/fixture_compose.dart';
import '../../tool/fixture/fixture_sessions.dart';
import 'fake_rtdb.dart';
import 'fake_stream.dart';
import 'label_finders.dart';
import 'ui.dart';

const composeBase = 'tutor/v1-e2e/sessions/$fixtureLiveSid';
const _phoneSize = Size(412, 915);

/// Opens the live session with the 3-question message as the latest turn.
Future<(FakeRtdb, FakeStream)> openComposer(
  WidgetTester t, {
  required bool phone,
  Size? size,
  List<String>? draft,
  bool questions = true,
  bool check = false,
  void Function(Map<String, Object?> msg)? edit,
}) async {
  debugPhone = phone;
  final db = fixtureDb();
  final msg = fixtureComposeMsg(fixtureNow);
  if (check) msg['check'] = fixtureComposeCheck;
  edit?.call(msg);
  if (!questions) {
    msg
      ..remove('questions')
      ..remove('choices');
  }
  db.root = setAt(db.root, '$composeBase/msgs/$fixtureComposeKey', msg);
  final stream = FakeStream();
  final s = await fixtureServices(db, stream);
  if (draft != null) {
    await s.kv.set(
      answersDraftKey(fixtureLiveSid, fixtureComposeKey),
      jsonEncode(draft),
    );
  }
  await pumpScreen(
    t,
    SessionScreen(services: s, now: () => DateTime(2030)),
    size: size ?? (phone ? _phoneSize : const Size(1366, 900)),
    settle: false,
  );
  for (final path in [
    'tutor/v1-e2e/live',
    '$composeBase/meta',
    '$composeBase/msgs',
  ]) {
    stream.emit(path, RtdbPut('/', getAt(db.root, path)));
    await t.pump();
  }
  await t.pumpAndSettle();
  return (db, stream);
}

/// Phone, a question with choices: opens its closed field (keyboard glyph).
Future<void> openField(WidgetTester t) async {
  await t.tap(glyphsLabelled('Type'));
  await t.pumpAndSettle();
}

// The tutor text is rich text (markdown spans).
Finder rich(String s) => find.textContaining(s, findRichText: true);

String boxText(WidgetTester t) =>
    t.widget<TextField>(find.byType(TextField)).controller!.text;

/// Phone: swipes right on the question on screen (the previous question).
Future<void> swipeBack(WidgetTester t) async {
  await t.drag(find.byType(QuestionLabel), const Offset(300, 0));
  await t.pumpAndSettle();
}
