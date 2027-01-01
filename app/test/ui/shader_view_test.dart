import 'dart:typed_data';

import 'package:design_system/testing.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/session/shader_gles.dart';
import 'package:tutor/session/shader_run.dart';
import 'package:tutor/ui/session/message_tile.dart';
import 'package:tutor/ui/session/shader_view.dart';

import '../support/no_words.dart';
import '../support/soft_gl.dart';
import '../support/ui.dart';

/// A run that counts its frames; from frame [failAt] on it fails.
class _FakeRun implements ShaderRun {
  new({this.animated = false, this.draggable = false, this.failAt = 1 << 30});

  @override
  final bool animated;
  @override
  final bool draggable;
  final int failAt;
  final List<double> frames = [];
  final List<(double, double)> drags = [];
  int disposed = 0;

  @override
  Uint8List frame(double seconds, {double x = kMiddle, double y = kMiddle}) {
    if (frames.length >= failAt) throw const ShaderError('stopped');
    frames.add(seconds);
    drags.add((x, y));
    return Uint8List(kShaderPixels * kShaderPixels * 4);
  }

  @override
  void dispose() => disposed++;
}

const _step = Shd(title: 'Smooth step', source: 'void main() {}');

void main() {
  softGl();

  Future<void> show(
    WidgetTester t,
    ShaderRun? Function(String) open, {
    Shd shader = _step,
    bool still = false,
  }) => pumpScreen(
    t,
    Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: ShaderView(shader, open: open),
        ),
      ),
    ),
    settle: false, // a moving one never settles
  );

  bool drawn(WidgetTester t) =>
      t.widget<RawImage>(find.byType(RawImage)).image != null;

  // The picture is decoded by the engine, outside the test's fake clock; the
  // first one of a run can take longer.
  Future<void> decode(WidgetTester t) async {
    var tries = 0;
    do {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump();
    } while (find.byType(RawImage).evaluate().isNotEmpty &&
        !drawn(t) &&
        ++tries < 40);
  }

  testWidgets('a still shader is drawn once and gives its context back', (
    t,
  ) async {
    final run = _FakeRun();
    final sources = <String>[];
    await show(t, (s) {
      sources.add(s);
      return run;
    });
    await decode(t);
    expect(drawn(t), isTrue);
    expect(sources, [_step.source]);
    expect([...run.frames, run.disposed], [0.0, 1]);
    expect(t.getSize(find.byType(RawImage)), const Size(256, 256));
    expect(find.text('Smooth step'), findsOneWidget);
    await expectNoWords(t, 'shader');
    await t.pumpWidget(const SizedBox());
    expect(run.disposed, 1);
  });

  testWidgets('a moving one runs on, until it leaves the chat', (t) async {
    final run = _FakeRun(animated: true);
    await show(t, (_) => run);
    await decode(t);
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(milliseconds: 500));
      await decode(t);
    }
    expect(run.frames.length, greaterThan(2));
    expect(run.frames.last, greaterThan(0.9));
    expect(run.disposed, 0);
    await t.pumpWidget(const SizedBox());
    expect(run.disposed, 1);
  });

  testWidgets('with animations off a moving one stays still', (t) async {
    final run = _FakeRun(animated: true);
    await show(t, (_) => run, still: true);
    await decode(t);
    await t.pump(const Duration(seconds: 1));
    expect([...run.frames, drawn(t)], [0.0, true]);
    await t.pumpWidget(const SizedBox());
    expect(run.disposed, 1);
  });

  testWidgets('a drag on the picture moves u_mouse, not the page', (t) async {
    final run = _FakeRun(draggable: true);
    final page = ScrollController();
    addTearDown(page.dispose);
    await pumpScreen(
      t,
      Scaffold(
        body: ListView(
          controller: page,
          children: [
            ShaderView(_step, open: (_) => run),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    await decode(t);
    expect([run.disposed, run.drags.single], [0, (128.0, 128.0)]);
    await expectNoWords(t, 'shader to drag on');

    final corner = t.getTopLeft(find.byType(RawImage));
    final finger = await t.startGesture(corner + const Offset(64, 200));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    await decode(t);
    expect(run.drags.last, (64.0, 56.0));
    // Outside the picture it stays on the edge.
    await finger.moveTo(corner + const Offset(400, 20));
    await t.pump(const Duration(milliseconds: 40));
    await decode(t);
    expect(run.drags.last, (256.0, 236.0));
    await finger.up();
    expect(page.offset, 0);

    // It rests: no clock, no more frames, and u_time never ran.
    await t.pumpAndSettle();
    final drawn = run.frames.length;
    await t.pump(const Duration(seconds: 1));
    expect(run.frames, List.filled(drawn, 0));

    await t.pumpWidget(const SizedBox());
    expect(run.disposed, 1);
  });

  testWidgets('a mouse needs no button, also with animations off', (t) async {
    final run = _FakeRun(draggable: true, animated: true);
    await show(t, (_) => run, still: true);
    await decode(t);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      t.getTopLeft(find.byType(RawImage)) + const Offset(10, 250),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    await decode(t);
    expect(run.drags.last, (10.0, 6.0));
    expect(run.frames.toSet(), {0.0});
  });

  testWidgets('a dragged shader that stops no longer takes the drag', (
    t,
  ) async {
    final run = _FakeRun(draggable: true, failAt: 1);
    await show(t, (_) => run);
    await decode(t);
    final finger = await t.startGesture(t.getCenter(find.byType(RawImage)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    expect(find.text('stopped'), findsOneWidget);
    await finger.moveBy(const Offset(5, 5));
    await finger.up();
    await t.pumpAndSettle();
    expect(run.disposed, 1);
  });

  testWidgets('a compile error shows its words and the code', (t) async {
    await show(t, (_) => throw const ShaderError("Line 1: 'x' : undeclared"));
    expect(find.text("Line 1: 'x' : undeclared"), findsOneWidget);
    expect(find.text(_step.source), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    await expectNoWords(t, 'shader error');
    await expectWcagAaa(t);
  });

  testWidgets('a shader that fails while it moves stops with a word', (
    t,
  ) async {
    final run = _FakeRun(animated: true, failAt: 1);
    await show(t, (_) => run);
    await decode(t);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('stopped'), findsOneWidget);
    expect(run.disposed, 1);
    await t.pumpAndSettle(); // the clock is off
  });

  testWidgets('another source is compiled, the same one is not again', (
    t,
  ) async {
    final runs = <_FakeRun>[];
    ShaderRun open(String _) => (runs..add(_FakeRun(animated: true))).last;
    await show(t, open);
    await show(
      t,
      open,
      shader: Shd(title: 'New', source: _step.source),
    );
    expect(runs, hasLength(1));
    await show(
      t,
      open,
      shader: const Shd(title: 'New', source: 'other'),
    );
    expect(runs.map((r) => r.disposed), [1, 0]);
    await decode(t);
    await t.pumpWidget(const SizedBox());
    expect(runs.last.disposed, 1);
  });

  testWidgets('the phone draws the picture, with no code under it', (t) async {
    // The phone's renderer itself, on this PC's OpenGL ES.
    ShaderRun? phone(String source) =>
        openGles(source, egl: 'libEGL.so.1', gles: 'libGLESv2.so.2');
    const red = Shd(
      title: 'Red',
      source: 'void main() { gl_FragColor = vec4(1.0, 0.0, 0.0, 1.0); }',
    );
    await show(t, phone, shader: red);
    await decode(t);
    expect(find.text(red.source), findsNothing);
    final picture = find.byType(RawImage);
    expect(t.getSize(picture), const Size.square(ShaderView.side));
    final image = t.widget<RawImage>(picture).image!;
    final rgba = await t.runAsync(image.toByteData);
    expect(rgba!.buffer.asUint8List().take(4), [255, 0, 0, 255]);
  });

  testWidgets('a message without OpenGL shows the code of its shader', (
    t,
  ) async {
    await pumpScreen(
      t,
      const Scaffold(
        body: MessageTile(
          message: Message(role: 'tutor', text: 'Look below.', shader: _step),
        ),
      ),
    );
    expect(find.text(_step.source), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    await expectNoWords(t, 'shader code');
  });
}
