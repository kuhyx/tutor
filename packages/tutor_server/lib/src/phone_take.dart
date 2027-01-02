/// Takes the lines of a phone's session into a transcript of this PC, and has
/// its minutes paid.
///
/// The transcript itself says what is taken: a line counts once it stands
/// there with its `phone_n`, or aside in `phone_refused/` when this PC may not
/// count it. The lines go in with one write, after the `phone_busy` event that
/// judges them, so a crash leaves nothing of them or all that is needed.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/phone_index.dart';
import 'package:tutor_server/src/phone_line.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

/// Whether [line] only says that the phone could not pay a minute, as it has
/// no key. Nothing of the lesson is lost with it.
bool _isUnpaidNote(Object? line) =>
    line is Json && line['type'] == 'credit' && line['recorded'] == false;

/// The take-in of one data folder.
class PhoneTake {
  /// For the sessions of [store]; what is refused is told in [reports].
  new(this.store, this.reports, {required this.warn});

  /// Has the transcripts.
  final Store store;

  /// Where he reads that turns are missing.
  final FeedbackLog reports;

  /// Takes a line for what goes wrong.
  final void Function(String) warn;

  /// Which sessions are from a phone.
  late final index = PhoneIndex(store.sessions, warn: warn);

  File _aside(String session, String device) =>
      File('${store.root.path}/phone_refused/$session.$device.jsonl');

  List<Json> _read(File file) =>
      file.existsSync() ? readTranscript(file, warn: warn) : [];

  /// Adds [events] with one write, on a line of their own.
  static void _append(File file, List<Json> events) {
    file.parent.createSync(recursive: true);
    final text = events
        .map((event) => '${pythonJsonEncode(event, ascii: false)}\n')
        .join();
    final out = file.openSync(mode: FileMode.append);
    try {
      final length = out.lengthSync();
      // A crash may have cut the last line short.
      final isCut = length > 0 && _lastByte(file, length) != 10;
      out
        ..writeStringSync(isCut ? '\n$text' : text)
        ..flushSync();
    } finally {
      out.closeSync();
    }
  }

  static int _lastByte(File file, int length) {
    final from = file.openSync();
    try {
      from.setPositionSync(length - 1);
      return from.readByteSync();
    } finally {
      from.closeSync();
    }
  }

  /// How many lines of [session] were refused.
  int refused(String session, String device) =>
      _read(_aside(session, device))
          .where((row) => !_isUnpaidNote(row['line']))
          .length;

  /// Takes in [lines], by number; gives how many this PC has now.
  ///
  /// It stops at a number that is missing and at a line from after [now]: both
  /// come later.
  int take(String session, String device, Map<int, Object?> lines, double now) {
    final file = store.transcript(session);
    final aside = _aside(session, device);
    final old = _read(file);
    final mark = PhoneMark.of(old);
    final checks = PhoneLines(
      device,
      foreign: old.isNotEmpty && mark?.device != device
          ? "the id is another device's session"
          : (mark?.isOfPc ?? false)
          ? 'the PC went on with it'
          : null,
    );
    final have = {
      for (final event in [...old, ..._read(aside)]) ?event['phone_n'],
    };
    old.forEach(checks.follow);
    final fresh = <Json>[];
    final refused = <Json>[];
    var number = 1;
    for (; have.contains(number) || lines.containsKey(number); number++) {
      if (have.contains(number)) continue;
      final line = lines[number];
      if ((lineTime(line) ?? 0) > now) break;
      if (checks.refusal(line) case final why?) {
        refused.add({'phone_n': number, 'why': why, 'line': line});
      } else {
        fresh.add(checks.cleaned(line! as Json, number));
        checks.follow(fresh.last);
      }
    }
    if (refused.isNotEmpty) _setAside(session, device, aside, refused);
    if (fresh.isNotEmpty) {
      _append(file, [
        ?_judged(session, [...old, ...fresh], now),
        ...fresh,
      ]);
    }
    return number - 1;
  }

  /// Keeps [refused] in [aside], and tells him once for each session.
  void _setAside(
    String session,
    String device,
    File aside,
    List<Json> refused,
  ) {
    final lost = refused.where((row) => !_isUnpaidNote(row['line']));
    if (lost.isNotEmpty) {
      warn(
        'phone session $session: ${lost.length} lines kept aside in '
        '${aside.path} (${lost.first['why']})',
      );
    }
    _append(aside, refused);
    final why = refused
        .where(
          (row) => switch (row['line']) {
            final Json line => timedEvents.contains(line['type']),
            _ => false,
          },
        )
        .firstOrNull?['why'];
    final key = '$session.$device';
    if (why == null ||
        reports.read().any((one) => one['phone_session'] == key)) {
      return;
    }
    reports.record({
      'category': 'other',
      'text':
          'Turns of the phone session $session were not taken in ($why), '
          'so they are not paid. They are in ${aside.path}.',
      'phone_session': key,
    });
  }

  /// The `phone_busy` event that [events] of [session] lack; null for none.
  ///
  /// Each other session counts whose file changed since this one began, also
  /// one of a phone: the one that is judged later gives way.
  Json? _judged(String session, List<Json> events, double now) {
    final mark = PhoneMark.of(events);
    if (mark == null) return null;
    final first = [
      for (final event in events)
        if (event.containsKey('phone_n')) eventTime(event),
    ].fold<double?>(null, (least, at) => min(least ?? at, at));
    final since = first ?? now;
    final spans = [...mark.counted];
    double? settled;
    for (final file in transcriptsIn(store.sessions)) {
      final name = file.uri.pathSegments.last.replaceFirst('.jsonl', '');
      // One that is older has no open window for an answer any more. Dart cuts
      // the time of a file to seconds.
      if (name == session ||
          !isSessionId(name) ||
          secondsOf(file.lastModifiedSync()) + 1 <
              min(since, now - outageCap - sendGrace)) {
        continue;
      }
      final replay = SessionReplay.of(file, warn: warn);
      if (replay == null) continue;
      final talk = replay.conversation;
      spans.addAll([
        for (final (from, to) in talk.clock.counted)
          if (from < mark.lastAt && to > since)
            (max(since, from), min(mark.lastAt, to)),
      ]);
      final window = talk.clock.openWindow(isPending: replay.pendingAt != null);
      if (talk.isStopped || window == null || now > window.$2 + sendGrace) {
        continue;
      }
      if (window.$1 < mark.lastAt) {
        settled = min(window.$1, settled ?? mark.lastAt);
      }
    }
    final joined = joinSpans(spans);
    final before = joinSpans(mark.counted);
    if (settled == mark.settled &&
        joined.length == before.length &&
        joined.indexed.every((one) => before[one.$1] == one.$2)) {
      return null;
    }
    return {
      'type': phoneBusy,
      't': now,
      'phone': mark.device,
      'spans': [
        for (final (from, to) in joined) [from, to],
      ],
      'settled': settled,
    };
  }

  /// Judges a held session again; gives its mark after that.
  PhoneMark? _rejudge(String session, double now) {
    final file = store.transcript(session);
    final events = _read(file);
    final mark = PhoneMark.of(events);
    if (mark == null || !mark.isHeld) return mark;
    final busy = _judged(session, events, now);
    if (busy == null) return mark;
    _append(file, [busy]);
    return PhoneMark.of([...events, busy]);
  }

  /// Judges [session] again if it is held, pays it with [pay], and notes
  /// whether more is due.
  ///
  /// The index has it before anything is paid: the sum of what is left over
  /// asks it for the newest one of the phone. One that the PC may go on with
  /// stays due for its day: minutes that are freed later are not on the clock
  /// of the lesson.
  Future<void> settle(
    String session,
    String device,
    double now,
    Future<bool> Function(String session) pay,
  ) async {
    if (!store.transcript(session).existsSync()) return; // no line may count
    index.write(session, device, isDue: true);
    final mark = _rejudge(session, now);
    final isPaid = await pay(session);
    final isToday =
        session.substring(0, 8) == localDay(now).day.replaceAll('-', '');
    final mayGoOn =
        mark != null && mark.isHandedOver && !mark.isOver && isToday;
    index.write(
      session,
      device,
      isDue: (mark?.isHeld ?? false) || mayGoOn || !isPaid,
    );
  }
}
