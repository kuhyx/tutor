import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/feedback/attach_pickers.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/ui/editor_screen.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/plan_screen.dart';
import 'package:tutor/ui/report_dialog.dart';
import 'package:tutor/ui/review_screen.dart';
import 'package:tutor/ui/transcript_screen.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/ui.dart';

void main() {
  testWidgets('only a text box: no chips, no scope; saved; failures kept', (
    t,
  ) async {
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    await pumpScreen(
      t,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showReport(
            context,
            s,
            route: '/session',
            session: '20261012-170448-5b71',
            msg: 'm0004',
          ),
          child: const Text('open'),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    // Only the text box: no category chips, no "about this message" row.
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byIcon(Icons.chat_bubble_outline), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await t.tap(glyphsLabelled('Save report'));
    await t.pumpAndSettle();
    expect(cueOfKind(CueKind.error), findsOneWidget); // empty: kept
    await t.enterText(find.byType(TextField), 'same image twice');
    // Offline: saved on the device at once, pushed once the DB answers.
    db.offline = true;
    await t.tap(glyphsLabelled('Save report'));
    await t.pumpAndSettle();
    expect(cueOfKind(CueKind.ok), findsOneWidget); // saved
    expect(getAt(db.root, 'tutor/v1-e2e/feedback'), isNull);
    db.offline = false;
    expect(await s.outbox.flush(), 1);
    final fb = getAt(db.root, 'tutor/v1-e2e/feedback')! as Map;
    final report = fb.values.single as Map;
    expect(report.containsKey('category'), isFalse);
    // Where the flag was clicked is still recorded.
    expect(report['msg'], 'm0004');
    expect(report['session'], '20261012-170448-5b71');
    await t.tap(glyphsLabelled('Close'));
    await t.pumpAndSettle();
    expect(cueOfKind(CueKind.ok), findsNothing);
  });

  testWidgets('attachments: paste, pick, camera, remove; text optional', (
    t,
  ) async {
    final db = fixtureDb();
    final s = await fixtureServices(db, FakeStream());
    final pastes = StreamController<Attachment>.broadcast();
    addTearDown(pastes.close);
    final png = Uint8List.fromList(_png);
    final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4 x'));
    var picks = 0;
    late BuildContext ctx;
    Future<List<Attachment>> files() async {
      picks++;
      if (picks == 2) throw StateError('picker gone');
      return [(name: 'rules.pdf', bytes: pdf), (name: 'notes.txt', bytes: pdf)];
    }

    await pumpScreen(
      t,
      Builder(
        builder: (context) {
          ctx = context;
          return const Text('root');
        },
      ),
    );
    showDialog<void>(
      context: ctx,
      builder: (_) => ReportDialog(
        sender: s.feedback,
        route: '/',
        pickers: AttachPickers(
          files: files,
          camera: () async => [(name: 'photo.jpg', bytes: png)],
          pastes: () => pastes.stream,
        ),
      ),
    );
    await t.pumpAndSettle();
    pastes.add((name: 'pasted.png', bytes: png));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Attached picture'), findsOneWidget);
    await t.tap(glyphsLabelled('Attach files'));
    await t.pumpAndSettle();
    expect(find.text('rules.pdf'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    await t.tap(glyphsLabelled('Take a photo'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Attached picture'), findsNWidgets(2));
    // A failing picker is shown and loses nothing.
    await t.tap(glyphsLabelled('Attach files'));
    await t.pumpAndSettle();
    expect(cueOfKind(CueKind.error), findsOneWidget);
    // The text file is removed before Save.
    await t.tap(
      find.descendant(
        of: find.byKey(const ValueKey('attachment-2')),
        matching: glyphsLabelled('Remove attachment'),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('notes.txt'), findsNothing);
    // No text: the files alone are a report.
    await t.tap(glyphsLabelled('Save report'));
    await t.pumpAndSettle();
    expect(cueOfKind(CueKind.ok), findsOneWidget);
    // A paste after Save is ignored.
    pastes.add((name: 'late.png', bytes: png));
    await t.pumpAndSettle();
    await s.outbox.flush();
    final report =
        (getAt(db.root, 'tutor/v1-e2e/feedback')! as Map).values.single as Map;
    final listed = (report['files'] as List).cast<Map<String, dynamic>>();
    expect(listed.map((f) => f['name']), [
      'pasted.png',
      'rules.pdf',
      'photo.jpg',
    ]);
    expect(report['text'], '');
    final up =
        getAt(db.root, 'tutor/v1-e2e/uploads/${listed[1]['upload']}/c0001')!
            as String;
    expect(base64Decode(up), pdf);
    await expectWcagAaa(t);
  });

  testWidgets('no camera off the phone; full list disables attach', (t) async {
    final s = await fixtureServices(fixtureDb(), FakeStream());
    final png = Uint8List.fromList(_png);
    late BuildContext ctx;
    await pumpScreen(
      t,
      Builder(
        builder: (context) {
          ctx = context;
          return const Text('root');
        },
      ),
    );
    showDialog<void>(
      context: ctx,
      builder: (_) => ReportDialog(
        sender: s.feedback,
        route: '/',
        pickers: AttachPickers(
          files: () async => [
            for (var i = 0; i < maxAttachments; i++)
              (name: 'x$i.bin', bytes: png),
          ],
          pastes: Stream.empty,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(glyphsLabelled('Take a photo'), findsNothing);
    await t.tap(glyphsLabelled('Attach files'));
    await t.pumpAndSettle();
    final attach = t.widget<GlyphButton>(glyphsLabelled('Attach files'));
    expect(attach.onPressed, isNull);
    await expectWcagAaa(t);
  });

  testWidgets('route strings open screens; unknown does nothing', (t) async {
    final db = fixtureDb();
    final stream = FakeStream();
    final s = await fixtureServices(db, stream);
    late BuildContext ctx;
    await pumpScreen(
      t,
      Builder(
        builder: (context) {
          ctx = context;
          return const Text('root');
        },
      ),
    );
    await openRoute(ctx, s, '/nowhere');
    for (final (route, screen) in [
      ('/plan/garden', PlanScreen),
      ('/history/20261011-090000-a1b2', TranscriptScreen),
      ('/review', ReviewScreen),
      ('/editor', EditorScreen),
      ('/report', ReportDialog),
    ]) {
      final opened = openRoute(ctx, s, route);
      await t.pumpAndSettle();
      expect(find.byType(screen), findsOneWidget, reason: route);
      Navigator.of(ctx).pop();
      await t.pumpAndSettle();
      await opened;
    }
  });
}

/// A 1x1 PNG, so the thumbnail decodes.
const List<int> _png = [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xf8, 0x0f, 0x00, 0x00,
  0x01, 0x01, 0x00, 0x05, 0x18, 0xd8, 0x4e, 0x8b, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];
