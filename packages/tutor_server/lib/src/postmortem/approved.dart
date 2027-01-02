/// Applies the part of a post-mortem that kuhy approved: the cards for the
/// modules that come later.
///
/// A module without a taught card is written anew first, as whoever writes
/// cards reads the lessons. One with taught cards only gets the new ones.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_renewal.dart';
import 'package:tutor_server/src/postmortem/applier.dart';
import 'package:tutor_server/src/postmortem/report.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/store.dart';

/// Applies them.
class ApprovedPart {
  /// Of [reports], with [applier]; [now] is the time in seconds.
  const new(this.reports, this.applier, {required this.now});

  /// The signed reports.
  final Reports reports;

  /// Adds the cards.
  final Applier applier;

  /// The time.
  final double Function() now;

  double? _appliedAt(String unit, int revision) {
    final mark = reports.files.applied(unit, revision);
    if (!mark.existsSync()) return null;
    try {
      return switch (pythonJsonDecodeBytes(mark.readAsBytesSync())) {
        {'at': final num at} => at.toDouble(),
        _ => null,
      };
    } on Exception catch (error) {
      applier.editor.all.warn(
        'apply-postmortem: unreadable marker ${mark.path}: $error',
      );
      return null;
    }
  }

  Future<String> _module(Json entry, int revision, Json later) async {
    final all = applier.editor.all;
    final subject = pythonStrOf(entry['subject']);
    final module = pythonStrOf(later['module']);
    final taught = all.fold().taughtIds(subject);
    final isOpen = all.subjects
        .cards(subject)
        .entries
        .any((one) => one.value.module == module && taught.contains(one.key));
    if (!isOpen) await renewCards(all, subject, module);
    final fronts = {
      for (final card in all.subjects.cards(subject).values)
        if (card.module == module) card.front,
    };
    var added = 0;
    for (final card in objectsIn(later['cards'])) {
      final front = textOr(card['front']);
      if (fronts.contains(front)) continue; // from a run before this one
      try {
        await applier.addSeeded(
          subject,
          module,
          origin: 'postmortem-future',
          unit: '${entry['unit']}-future',
          revision: revision,
          front: front,
          back: textOr(card['back']),
        );
      } on RequestError catch (error) {
        all.warn('apply-postmortem: $front not added: ${error.message}');
        continue;
      }
      added++;
    }
    return '$module: ${isOpen ? '' : 'regenerated + '}$added card(s)';
  }

  /// Applies the newest revision of [unit], or only its modules in [only]; what
  /// to print, and the exit code. A second time only if [isForced].
  Future<({int code, String text})> apply(
    String unit, {
    Set<String> only = const {},
    bool isForced = false,
  }) async {
    final entry = reports.latest(unit);
    final revision = switch (entry?['rev']) {
      final int number => number,
      _ => 0,
    };
    if (entry != null && !isForced) {
      if (_appliedAt(unit, revision) case final at?) {
        return (
          code: 0,
          text:
              'already applied ${_minuteOf(at)}: $unit rev $revision '
              '(--force to redo)',
        );
      }
    }
    final lines = [
      for (final later in objectsIn(entry?['future']))
        if (only.isEmpty || only.contains(later['module']))
          await _module(entry!, revision, later),
    ];
    if (lines.isEmpty) {
      return (
        code: 1,
        text: 'nothing applied: no signed post-mortem proposal for $unit',
      );
    }
    reports.files.applied(unit, revision)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        pythonJsonEncode({
          'unit': unit,
          'rev': revision,
          'at': now(),
          'lines': lines,
        }, indent: 1),
      );
    return (code: 0, text: lines.join('\n'));
  }
}

String _minuteOf(double at) {
  final time = DateTime.fromMillisecondsSinceEpoch((at * 1000).floor());
  String two(int number) => '$number'.padLeft(2, '0');
  return '${dayOfSeconds(at)} ${two(time.hour)}:${two(time.minute)}';
}
