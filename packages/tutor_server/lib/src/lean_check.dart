/// The proofs on the cards of a subject with `"code_check": "lean"`: each must
/// compile against Mathlib, and do its own work.
///
/// An open Lean ([LeanRepl]) checks one card in milliseconds. Without it all
/// cards go in one file, each in a namespace of its own.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/lean_repl.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

const _mostWhy = 600;
const _head = 'import Mathlib\n';

final RegExp _import = pythonRegExp(r'^\s*import\s.*$', multiLine: true);
final RegExp _cheat = pythonRegExp(r'\b(sorry|admit|axiom|native_decide)\b');
final RegExp _message = pythonRegExp(
  r'^card\.lean:(\d+):\d+: (error|warning)',
  multiLine: true,
);
final RegExp _edges = RegExp(r'^\n+|\n+$');

typedef _Message = ({int line, String severity, String text});

/// Whether [profile] asks for proofs that Lean takes.
bool wantsLean(Json? profile) => profile?['code_check'] == 'lean';

String _body(String code) =>
    code.replaceAll(_import, '').replaceAll(_edges, '');

bool _fails(String severity, String text) =>
    severity == 'error' ||
    text.contains("declaration uses 'sorry'") ||
    text.contains('declaration uses `sorry`');

List<_Message> _messages(String out) {
  final hits = [..._message.allMatches(out)];
  return [
    for (final (at, hit) in hits.indexed)
      (
        line: int.parse(hit[1]!),
        severity: hit[2]!,
        text: pythonStrip(
          out.substring(
            hit.start,
            at + 1 < hits.length ? hits[at + 1].start : null,
          ),
        ),
      ),
  ];
}

String _lastChars(String text, int most) =>
    String.fromCharCodes(text.runes.skip(max(0, lengthOf(text) - most)));

/// Checks proofs.
class LeanCheck {
  /// In the Lake project of [repl], with [lake] when it is there.
  const new({
    required this.repl,
    required this.lake,
    required this.warn,
    this.limit = const Duration(minutes: 15),
    this.cardLimit = const Duration(minutes: 5),
  });

  /// Where the install of kuhy has them, or as [environment] says.
  factory ofUser({
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final known = environment ?? Platform.environment;
    final home = known['HOME'] ?? '';
    return LeanCheck(
      repl: LeanRepl(
        binary:
            known['TUTOR_LEAN_REPL'] ??
            '$home/.cache/tutor/lean/repl/.lake/build/bin/repl',
        project: known['TUTOR_LEAN_DIR'] ?? '$home/.cache/tutor/lean/tutorlean',
      ),
      lake: [
        for (final folder in (known['PATH'] ?? '').split(':'))
          if (folder.isNotEmpty) '$folder/lake',
        '$home/.elan/bin/lake',
      ].where((path) => File(path).existsSync()).firstOrNull,
      warn: warn,
    );
  }

  /// The open Lean.
  final LeanRepl repl;

  /// The build tool of Lean; null when it is not installed.
  final String? lake;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// For one compile of many cards.
  final Duration limit;

  /// For one card in the open Lean.
  final Duration cardLimit;

  String _lake() {
    final found = lake;
    if (found != null && File('${repl.project}/lakefile.toml').existsSync()) {
      return found;
    }
    throw RequestError(
      RequestCode.modelError,
      "Lean is not installed: need elan's lake and a Mathlib project in "
      '${repl.project} (set TUTOR_LEAN_DIR)',
    );
  }

  Future<(int, String)> _compile(String text) async {
    final lake = _lake();
    final folder = Directory(repl.project).createTempSync('tutor_check_');
    try {
      final file = File('${folder.path}/card.lean')..writeAsStringSync(text);
      final process = await Process.start('setsid', [
        lake,
        'env',
        'lean',
        file.path,
      ], workingDirectory: repl.project);
      unawaited(process.stdin.close());
      final said = (
        process.stdout.transform(systemEncoding.decoder).join(),
        process.stderr.transform(systemEncoding.decoder).join(),
      ).wait;
      final int code;
      try {
        code = await process.exitCode.timeout(limit);
      } on TimeoutException {
        Process.runSync('kill', ['-KILL', '--', '-${process.pid}']);
        await said;
        throw RequestError(
          RequestCode.modelError,
          'Lean took over ${limit.inSeconds} s on '
          '${'\n'.allMatches(text).length} lines',
        );
      }
      final (out, err) = await said;
      return (code, '$out$err'.replaceAll(file.path, 'card.lean'));
    } finally {
      folder.deleteSync(recursive: true);
    }
  }

  /// One card in the open Lean: why it fails, or null.
  Future<String?> _warm(String code) async {
    final List<Json> said;
    try {
      said = await repl.run(_body(code), _lake(), cardLimit);
    } on LeanCrash catch (error) {
      warn('lean REPL failed ($error): compiling the card cold');
      return await _single(code);
    } on TimeoutException catch (error) {
      throw RequestError(RequestCode.modelError, error.message ?? '$error');
    }
    final bad = [
      for (final one in said)
        if ((pythonStrOf(one['severity']), textOr(one['data']))
            case (final severity, final text) when _fails(severity, text))
          'line ${_at(one, 'line')}:${_at(one, 'column')}: $severity: $text',
    ];
    return bad.isEmpty ? null : firstChars(bad.join('\n'), _mostWhy);
  }

  static Object? _at(Json message, String name) => switch (message['pos']) {
    final Json place when place.containsKey(name) => place[name],
    _ => 0,
  };

  /// All cards in one file; null when a message is on none of them.
  Future<Map<String, String>?> _batch(Map<String, String> codes) async {
    final lines = ['import Mathlib'];
    final spans = <(String, int, int)>[];
    for (final (at, MapEntry(key: id, value: code)) in codes.entries.indexed) {
      lines.add('namespace TutorCard$at');
      final before = lines.length;
      lines.addAll(_body(code).split('\n'));
      spans.add((id, before, lines.length));
      lines.add('end TutorCard$at');
    }
    final (result, out) = await _compile('${lines.join('\n')}\n');
    final why = <String, String>{};
    for (final (:line, :severity, :text) in _messages(out)) {
      if (!_fails(severity, text)) continue;
      final owner = spans
          .where((one) => one.$2 < line && line <= one.$3)
          .firstOrNull;
      if (owner == null) return null; // an open comment ran past its card
      final (id, before, _) = owner;
      final said = text.replaceFirst(
        'card.lean:$line:',
        'line ${line - before}:',
      );
      why[id] = firstChars(pythonStrip('${why[id] ?? ''}\n$said'), _mostWhy);
    }
    if (result != 0 && why.isEmpty) {
      warn('lean failed with no card message: ${_lastChars(out, _mostWhy)}');
      return null;
    }
    return why;
  }

  /// One card in a file of its own: why it fails, or null.
  Future<String?> _single(String code) async {
    final (result, out) = await _compile('$_head${_body(code)}\n');
    final bad = [
      for (final (:line, :severity, :text) in _messages(out))
        if (_fails(severity, text))
          // The first line is the import.
          text.replaceFirst('card.lean:$line:', 'line ${line - 1}:'),
    ];
    if (bad.isNotEmpty) return firstChars(bad.join('\n'), _mostWhy);
    return result == 0
        ? null
        : 'Lean exited $result: ${_lastChars(pythonStrip(out), _mostWhy)}';
  }

  Future<Map<String, String>> _each(
    Map<String, String> codes,
    Future<String?> Function(String code) ask,
  ) async => {
    for (final MapEntry(key: id, value: code) in codes.entries)
      id: ?await ask(code),
  };

  /// Why the proof of each card fails; a card that is good is not there.
  Future<Map<String, String>> check(Map<String, String> codes) async {
    final why = <String, String>{};
    final todo = <String, String>{};
    for (final MapEntry(key: id, value: code) in codes.entries) {
      final cheat = _cheat.firstMatch(code);
      if (pythonStrip(code).isEmpty) {
        why[id] = 'no Lean proof in `code`; this subject needs one per card';
      } else if (cheat != null) {
        why[id] = 'the Lean proof uses `${cheat[1]}`; prove it for real';
      } else {
        todo[id] = code;
      }
    }
    if (todo.isEmpty) return why;
    Map<String, String>? found;
    if (repl.isBuilt) {
      found = await _each(todo, _warm);
    } else {
      found = await _batch(todo);
      if (found == null) {
        warn('lean batch unreadable: compiling ${todo.length} cards alone');
        found = await _each(todo, _single);
      }
    }
    return {
      ...why,
      for (final MapEntry(key: id, value: said) in found.entries)
        id: 'Lean refused the proof: $said',
    };
  }
}
