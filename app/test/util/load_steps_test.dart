import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/util/load_steps.dart';

/// Lets the microtask that tells the listeners run.
Future<void> _told() => Future<void>.delayed(Duration.zero);

void main() {
  const three = [LoadStep.send, LoadStep.queue, LoadStep.claim];

  group('LoadTrack', () {
    test('starts at its first step and counts what remains', () {
      final track = LoadTrack(three);
      expect(track.step, LoadStep.send);
      expect(track.number, 1);
      expect(track.total, 3);
      expect(track.remaining, 2);
      expect(track.steps, three);
      expect(track.isDone, isFalse);
    });

    test('a wait without steps has none to show', () {
      final track = LoadTrack(const []);
      expect(track.step, isNull);
      expect(track.number, 0);
      expect(track.total, 0);
      expect(track.remaining, 0);
      track.also([LoadStep.save]);
      expect(track.step, LoadStep.save);
    });

    test('goes on from a wait that came before: its steps and its time', () {
      final track = LoadTrack(
        three,
        before: 2,
        since: DateTime(2026, 1, 1, 12),
        clock: () => DateTime(2026, 1, 1, 12, 0, 9),
      );
      expect((track.number, track.total, track.remaining), (3, 5, 2));
      expect(track.elapsed, const Duration(seconds: 9));
      expect([for (var i = 0; i < 5; i++) track.fill(i)], [1, 1, 0, 0, 0]);
      track.at(LoadStep.queue, part: 1, of: 2);
      expect([for (var i = 0; i < 5; i++) track.fill(i)], [1, 1, 1, 0.5, 0]);
    });

    test('goes forward only, and only through planned steps', () {
      final track = LoadTrack(three)
        ..at(LoadStep.claim)
        ..at(LoadStep.send)
        ..at(LoadStep.think);
      expect(track.step, LoadStep.claim);
      expect(track.remaining, 0);
    });

    test('the segments fill up with the parts of the running step', () {
      final track = LoadTrack(three)..at(LoadStep.queue, part: 1, of: 4);
      expect(track.part, 1);
      expect(track.of, 4);
      expect([for (var i = 0; i < 3; i++) track.fill(i)], [1, 0.25, 0]);
      track.at(LoadStep.claim);
      expect([for (var i = 0; i < 3; i++) track.fill(i)], [1, 1, 0]);
      track.done();
      expect([for (var i = 0; i < 3; i++) track.fill(i)], [1, 1, 1]);
    });

    test('odd part counts stay inside the step', () {
      final track = LoadTrack(three)..at(LoadStep.send, part: 9, of: 4);
      expect(track.part, 4);
      track.at(LoadStep.queue, part: 2, of: -1);
      expect(track.of, 0);
      expect(track.part, 0);
    });

    test('a step found on the way runs after the current one', () {
      final track = LoadTrack(three)
        ..at(LoadStep.queue)
        ..also([LoadStep.images, LoadStep.claim, LoadStep.checkImages]);
      expect(track.steps, [
        LoadStep.send,
        LoadStep.queue,
        LoadStep.images,
        LoadStep.checkImages,
        LoadStep.claim,
      ]);
      expect(track.step, LoadStep.queue);
      track.reach(LoadStep.think);
      expect(track.step, LoadStep.think);
      expect(track.total, 6);
    });

    test('a step that is over hands on to the next one', () {
      final plan = LoadTrack(Steps.plan)..at(LoadStep.send);
      final track = LoadTrack(three, parent: plan)..passed(LoadStep.queue);
      expect(track.step, LoadStep.send, reason: 'queue does not run yet');
      track.passed(LoadStep.send);
      expect(track.step, LoadStep.queue);
      expect(plan.step, LoadStep.queue);
      track
        ..at(LoadStep.claim)
        ..passed(LoadStep.claim);
      expect(track.step, LoadStep.claim, reason: 'the last step stays');
      final over = LoadTrack(three)
        ..done()
        ..passed(LoadStep.send);
      expect(over.step, LoadStep.send);
      expect((LoadTrack(const [])..passed(LoadStep.send)).step, isNull);
    });

    test('once done it stands still', () {
      final track = LoadTrack(three)
        ..done()
        ..done()
        ..at(LoadStep.queue)
        ..also([LoadStep.think]);
      expect(track.isDone, isTrue);
      expect(track.number, 1);
      expect(track.total, 3);
    });

    test('the bigger wait around it moves too', () {
      final plan = LoadTrack(Steps.plan);
      LoadTrack(Steps.request, parent: plan)
        ..at(LoadStep.claim)
        ..also([LoadStep.images]);
      expect(plan.step, LoadStep.claim);
      expect(plan.steps, contains(LoadStep.images));
    });

    test('tells its listeners once, after the code that moved it', () async {
      var told = 0;
      final track = LoadTrack(three)
        ..addListener(() => told++)
        ..at(LoadStep.queue)
        ..at(LoadStep.claim);
      expect(told, 0);
      await _told();
      expect(told, 1);
      track
        ..at(LoadStep.claim)
        ..also([LoadStep.send]);
      await _told();
      expect(told, 1, reason: 'nothing changed');
    });

    test('counts the time from its start, never below zero', () {
      var now = DateTime(2026, 12, 24, 21);
      final track = LoadTrack(three, clock: () => now);
      now = now.add(const Duration(seconds: 7));
      expect(track.elapsed, const Duration(seconds: 7));
      now = now.subtract(const Duration(minutes: 1));
      expect(track.elapsed, Duration.zero);
    });

    test('can have begun earlier than now', () {
      final now = DateTime(2026, 12, 24, 21);
      final since = now.subtract(const Duration(minutes: 2));
      final track = LoadTrack(three, since: since, clock: () => now);
      expect(track.elapsed, const Duration(minutes: 2));
    });
  });

  group('LoadTrack.current', () {
    test('is the wait the code runs in, across an await', () async {
      expect(LoadTrack.current, isNull);
      final track = LoadTrack(three);
      await track.run(() async {
        await _told();
        LoadTrack.current?.at(LoadStep.queue);
      });
      expect(track.step, LoadStep.queue);
    });

    test('is null for work set aside, and once the wait is over', () {
      final track = LoadTrack(three);
      track.run(() {
        LoadTrack.aside(() => expect(LoadTrack.current, isNull));
        expect(LoadTrack.current, same(track));
        track.done();
        expect(LoadTrack.current, isNull);
      });
    });

    test('follow ends the wait with the work, also when it fails', () async {
      final good = LoadTrack(three);
      expect(await good.follow(() async => LoadTrack.current), same(good));
      expect(good.isDone, isTrue);
      final bad = LoadTrack(three);
      await expectLater(
        bad.follow<void>(() async => throw StateError('no')),
        throwsStateError,
      );
      expect(bad.isDone, isTrue);
    });
  });

  test('Load runs its work at once, as its own wait', () async {
    final gate = Completer<int>();
    final load = Load(Steps.stats, () {
      LoadTrack.current?.at(LoadStep.stats);
      return gate.future;
    });
    expect(load.track.step, LoadStep.stats);
    expect(load.track.isDone, isFalse);
    gate.complete(3);
    expect(await load.future, 3);
    expect(load.track.isDone, isTrue);
  });

  group('Steps', () {
    test('only a request the tutor answers has a thinking step', () {
      final thinks = {
        for (final kind in RequestKind.values)
          if (Steps.of(kind).contains(LoadStep.think)) kind,
      };
      expect(thinks, {
        RequestKind.sessionStart,
        RequestKind.sessionResume,
        RequestKind.message,
        RequestKind.next,
        RequestKind.followUpOpen,
      });
      expect(Steps.of(RequestKind.cardEdit), Steps.request);
    });

    test('each phase the PC reports is a step', () {
      expect(
        {for (final phase in Phase.values) phase: Steps.ofPhase(phase)},
        {
          Phase.claimed: LoadStep.claim,
          Phase.thinking: LoadStep.think,
          Phase.images: LoadStep.images,
          Phase.checkingImages: LoadStep.checkImages,
          Phase.publishing: LoadStep.publish,
          Phase.unknown: null,
        },
      );
    });

    test('no wait lists a step twice, and every step has its words', () {
      for (final steps in [
        Steps.gate,
        Steps.key,
        Steps.request,
        Steps.tutorRequest,
        Steps.home,
        Steps.plan,
        Steps.subject,
        Steps.stats,
        Steps.progress,
        Steps.charts,
        Steps.sessions,
        Steps.transcript,
      ]) {
        expect(steps.toSet(), hasLength(steps.length), reason: '$steps');
      }
      final words = {for (final step in LoadStep.values) step.spoken};
      expect(words, hasLength(LoadStep.values.length));
      expect(words, everyElement(isNotEmpty));
    });
  });
}
