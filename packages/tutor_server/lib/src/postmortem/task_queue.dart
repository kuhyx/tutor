/// The tasks that a post-mortem gives to the todo app.
///
/// A task waits in `tasks/NAME.json` until the app took it, then it is
/// `NAME.filed.json`. So no task is lost while the app is down, and none is
/// filed twice.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _repo = 'kuhyx/tutor';
const _usualUrl = 'http://127.0.0.1:8735/mcp';
const _protocol = '2025-03-26';
const _limit = Duration(seconds: 10);
const _filed = '.filed.json';
const _asked = ['repo', 'title', 'body', 'priority'];

/// The todo app did not take the task.
class TodoError implements Exception {
  /// With the reason.
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// What the app answered: the id of its session, if it gave one, and the text.
typedef TodoReply = ({String? session, String text});

/// Sends one message to the app.
typedef TodoPost = Future<TodoReply> Function(
  String url,
  Map<String, String> headers,
  Json message,
);

/// Sends [message] to [url]; a [TodoError] when nobody takes it.
Future<TodoReply> postToTodo(
  String url,
  Map<String, String> headers,
  Json message,
) async {
  final client = HttpClient()..connectionTimeout = _limit;
  try {
    final ask = await client.postUrl(Uri.parse(url)).timeout(_limit);
    headers.forEach(ask.headers.set);
    ask.add(utf8.encode(jsonEncode(message)));
    final answer = await ask.close().timeout(_limit);
    if (answer.statusCode >= 300) {
      throw TodoError('cannot reach $url: HTTP ${answer.statusCode}');
    }
    final bytes = await answer.timeout(_limit).expand((part) => part).toList();
    return (
      session: answer.headers.value('mcp-session-id'),
      text: utf8.decode(bytes, allowMalformed: true),
    );
  } on IOException catch (error) {
    throw TodoError('cannot reach $url: $error');
  } on TimeoutException catch (error) {
    throw TodoError('cannot reach $url: $error');
  } finally {
    client.close(force: true);
  }
}

/// The tasks.
class TaskQueue {
  /// In [folder]; [environment] says where the app is, and [post] calls it.
  const new(
    this.folder, {
    required this.environment,
    required this.warn,
    this.post = postToTodo,
  });

  /// The waiting ones.
  final Directory folder;

  /// `TUTOR_TODO_URL`, `TUTOR_TODO_TOKEN_FILE` and `HOME`.
  final Map<String, String> environment;

  /// Gets a line for the log.
  final void Function(String) warn;

  /// The app.
  final TodoPost post;

  /// Adds a task; false if there was one of this [name] before.
  bool add(String name, String title, String body) {
    final file = File('${folder.path}/${fileNameOf(name)}.json');
    if (file.existsSync() || _doneOf(file).existsSync()) return false;
    folder.createSync(recursive: true);
    final task = {
      'title': title,
      'body': body,
      'priority': 'high',
      'repo': _repo,
    };
    file.writeAsStringSync(pythonJsonEncode(task, indent: 1));
    return true;
  }

  static File _doneOf(File file) =>
      File(file.path.replaceFirst(RegExp(r'\.json$'), _filed));

  /// The ones that are not filed yet.
  List<File> waiting() => [
    if (folder.existsSync())
      for (final file in folder.listSync().whereType<File>())
        if (file.path.endsWith('.json') && !file.path.endsWith(_filed)) file,
  ]..sort((a, b) => compareByCodePoint(a.path, b.path));

  String _token() {
    final set = environment['TUTOR_TODO_TOKEN_FILE'] ?? '';
    final path = set.isEmpty
        ? '${environment['HOME']}/.config/tutor/todo_token'
        : set;
    final String found;
    try {
      found = pythonStrip(File(path).readAsStringSync());
    } on FileSystemException catch (error) {
      throw TodoError('no todo token: $error');
    }
    if (found.isEmpty) throw TodoError('empty todo token $path');
    return found;
  }

  /// The message in a plain reply or in an event stream.
  Json _messageIn(String text) {
    final lines = [
      pythonStrip(text),
      for (final line in pythonSplitLines(text))
        pythonStrip(line.startsWith('data:') ? line.substring(5) : line),
    ];
    for (final line in lines.where((line) => line.startsWith('{'))) {
      try {
        return pythonJsonDecode(line)! as Json;
      } on FormatException catch (error) {
        warn('todo MCP: a reply line is not JSON: ${error.message}');
      }
    }
    return {};
  }

  /// Gives [task] to the app now; what the app says.
  Future<String> file(Json task) async {
    for (final name in _asked) {
      if (!task.containsKey(name)) throw TodoError('the task has no $name');
    }
    final set = environment['TUTOR_TODO_URL'] ?? '';
    final url = set.isEmpty ? _usualUrl : set;
    final headers = {
      'Authorization': 'Bearer ${_token()}',
      'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream',
    };
    final hello = await post(url, headers, {
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': _protocol,
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'tutor-postmortem', 'version': '1'},
      },
    });
    if (hello.session case final id? when id.isNotEmpty) {
      headers['Mcp-Session-Id'] = id;
    }
    await post(url, headers, {
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });
    final answer = await post(url, headers, {
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/call',
      'params': {
        'name': 'add_task',
        'arguments': {for (final name in _asked) name: pythonStrOf(task[name])},
      },
    });
    final result = _messageIn(answer.text)['result'];
    if (result is! Json || pythonTruthOf(result['isError'])) {
      throw TodoError(
        'add_task failed: ${reprOf(firstChars(answer.text, 200))}',
      );
    }
    return [
      if (result['content'] case final List<Object?> parts)
        for (final part in parts.whereType<Json>())
          if (part.containsKey('text')) pythonStrOf(part['text']) else '',
    ].join('\n');
  }

  /// Files all that wait; how many it filed. What fails waits on.
  Future<int> flush() async {
    var count = 0;
    for (final waits in waiting()) {
      try {
        final task = pythonJsonDecodeBytes(waits.readAsBytesSync());
        if (task is! Json) throw const TodoError('it is no object');
        final said = await file(task);
        waits
          ..writeAsStringSync(
            pythonJsonEncode({...task, 'filed': said}, indent: 1),
          )
          ..renameSync(_doneOf(waits).path);
      } on Exception catch (error) {
        warn('post-mortem task ${waits.path} not filed: $error');
        continue;
      }
      count++;
    }
    return count;
  }
}
