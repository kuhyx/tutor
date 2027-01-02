/// A change of the app itself that the tutor asks for (the card edit `app`).
///
/// Each request is one record in the report `tutor-requests.json` of the board
/// of app errors, which builds and ships it. The record never changes after,
/// so a finished one is not opened again. The data folder keeps every request
/// in `app_requests.jsonl`; a server on a copy of the data files nothing.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The card edit that asks for it.
const appOp = 'app';

const _app = 'tutor-requests';
const _mostInSession = 3;
const _mostText = 1000;
const _mostSaid = 1500;

/// A change, why, and where it was asked; [learner] is his last message.
typedef AppAsk = ({
  String text,
  String reason,
  String learner,
  String session,
  String subject,
  String card,
});

/// The folder of the board, which `XDG_STATE_HOME` moves.
Directory boardFolder(Map<String, String> environment) {
  final said = environment['XDG_STATE_HOME'] ?? '';
  final base = said.isEmpty ? '${environment['HOME']}/.local/state' : said;
  return Directory('$base/app-errors');
}

String _flat(String text, int most) =>
    firstChars(splitWords(text).join(' '), most);

Json _record(Json request) {
  final reason = request['reason']! as String;
  return {
    'app': _app,
    'repo': 'kuhyx/tutor',
    'signature': request['signature'],
    'kind': 'request.app',
    'message': request['text'],
    'top_frame': null,
    'count': 1,
    'first_seen': request['at'],
    'last_seen': request['at'],
    'build': 0,
    'version_name': null,
    'detail':
        'The learner asked, verbatim: "${request['learner']}". '
        'Why (the tutor): ${reason.isEmpty ? '-' : reason}. '
        'Session ${request['session']}, '
        'card ${request['subject']}/${request['card']}.',
    'open': true,
  };
}

/// Files the changes of the app.
class AppChanges {
  /// Keeps them in [data]; without a [board] they stay there.
  const new(this.data, {required this.board, required this.warn, this.clock});

  /// The data folder.
  final Directory data;

  /// The folder of the board.
  final Directory? board;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// The time, for the tests.
  final DateTime Function()? clock;

  File get _file => File('${data.path}/app_requests.jsonl');

  List<Json> _asked() {
    if (!_file.existsSync()) return [];
    final rows = <Json>[];
    for (final line in pythonSplitLines(_file.readAsStringSync())) {
      try {
        if (pythonJsonDecode(line) case final Json row) rows.add(row);
      } on FormatException catch (error) {
        warn('app request history: a line is not JSON: $error');
      }
    }
    return rows;
  }

  void _publish(Json request, Directory folder) {
    final file = File('${folder.path}/$_app.json');
    final errors = <Json>[];
    if (file.existsSync()) {
      try {
        final found = pythonJsonDecodeBytes(file.readAsBytesSync());
        if (found case {'errors': final List<Object?> known}) {
          errors.addAll(known.whereType<Json>());
        }
      } on FileSystemException catch (error) {
        warn('${file.path} unreadable, written anew: $error');
      } on FormatException catch (error) {
        warn('${file.path} unreadable, written anew: $error');
      }
    }
    errors
      ..removeWhere((one) => one['signature'] == request['signature'])
      ..add(_record(request));
    folder.createSync(recursive: true);
    // The board reads each *.json, so this is none.
    File('${file.path}.tmp')
      ..writeAsStringSync(
        const JsonEncoder.withIndent(' ')
            .convert({'version': 1, 'errors': errors}),
      )
      ..renameSync(file.path);
  }

  /// Files [ask] and gives the line for the page, or throws a refusal.
  String request(AppAsk ask) {
    final text = _flat(ask.text, _mostText);
    if (text.isEmpty) {
      throw refusal(
        'app needs `text`: the change to the app, precise and testable',
      );
    }
    final now = (clock ?? DateTime.now)().toUtc();
    final digest = sha256.convert(utf8.encode('${ask.session}|$text'));
    final row = <String, Object?>{
      'signature': 'app-${'$digest'.substring(0, 12)}',
      'at': '${now.toIso8601String().substring(0, 19)}+00:00',
      'text': text,
      'reason': _flat(ask.reason, _mostText),
      'learner': _flat(ask.learner, _mostSaid).replaceAll('"', "'"),
      'session': ask.session,
      'subject': ask.subject,
      'card': ask.card,
    };
    final asked = _asked();
    if (asked.any((one) => one['signature'] == row['signature'])) {
      return 'App change already requested: $text';
    }
    final here = asked.where((one) => one['session'] == ask.session);
    if (here.length >= _mostInSession) {
      throw refusal(
        'at most $_mostInSession app changes a session; this one was not filed',
      );
    }
    final folder = board;
    if (folder != null) _publish(row, folder);
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      '${pythonJsonEncode({...row, 'filed': folder != null})}\n',
      mode: FileMode.append,
    );
    return 'App change requested: $text';
  }
}
