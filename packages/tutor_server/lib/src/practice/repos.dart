/// The git repos of kuhy as text for a practice task; nothing here writes.
///
/// A repo is a folder in `$TUTOR_PRACTICE_ROOT`, else `~/src`. Only tracked
/// files are read, no secret, no binary, and every text is cut. The folder
/// with the data of the tutor is never one.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show RelayLog;
import 'package:tutor_server/src/python_text.dart';

const int _longest = 12000;
const int _mostPaths = 300;
const int _mostRepos = 30;
const int _commitsShown = 15;
const _patience = Duration(seconds: 20);
const _secret = [
  '.env*', '*secret*', '*credential*', '*.pem', '*.key', 'id_rsa*', //
  '*firebase_local*', '*.lcov',
];
final _name = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
final _commit = RegExp(r'^[0-9a-f]{7,40}$');

/// A repo, a path or a commit that is refused.
class RepoError implements Exception {
  /// Because of [message].
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

String _cut(String text) => lengthOf(text) <= _longest
    ? text
    : '${firstChars(text, _longest)}\n[... cut at $_longest chars]';

/// Reads the repos.
class Repos {
  /// Those in [root], with the data of the tutor in [data].
  new(this.root, this.data, {required this.log, this.start = Process.start});

  /// The repos of this user.
  factory ofUser(Directory data, {required RelayLog log}) {
    final env = Platform.environment;
    final said = env['TUTOR_PRACTICE_ROOT'] ?? '';
    return Repos(
      Directory(said.isEmpty ? '${env['HOME']}/src' : said),
      data,
      log: log,
    );
  }

  /// Where they are.
  final Directory root;

  /// The data of the tutor.
  final Directory data;

  /// Is told of a repo that is left out.
  final RelayLog log;

  /// Starts a program with its words.
  final Future<Process> Function(String program, List<String> words) start;

  Future<String> _git(Directory repo, List<String> words) async {
    final run = await start('git', [
      '-c', 'core.fsmonitor=false', '-C', repo.path, ...words, //
    ]);
    await run.stdin.close();
    final (out, _, code) =
        await (
          run.stdout.expand((part) => part).toList(),
          run.stderr.drain<void>(),
          run.exitCode,
        ).wait.timeout(
          _patience,
          onTimeout: () {
            run.kill(.sigkill);
            throw RepoError('git ${words.first} took too long');
          },
        );
    if (code != 0) {
      final name = repo.path.split('/').last;
      throw RepoError('git ${words.first} failed in $name');
    }
    return utf8.decode(out, allowMalformed: true);
  }

  /// The folder of the repo [name].
  Directory folder(String name) {
    final base = root.existsSync()
        ? root.resolveSymbolicLinksSync()
        : root.absolute.path;
    final asked = Directory('$base/$name');
    if (!_name.hasMatch(name) || !asked.existsSync()) _missing(name);
    final path = asked.resolveSymbolicLinksSync();
    if (File(path).parent.path != base || !_isRepo(path)) _missing(name);
    final own = data.existsSync()
        ? data.resolveSymbolicLinksSync()
        : data.absolute.path;
    if (own == path || own.startsWith('$path/')) {
      throw RepoError("$name holds the tutor's data");
    }
    return Directory(path);
  }

  static Never _missing(String name) =>
      throw RepoError('no repo ${pythonReprOf(name)}');

  static bool _isRepo(String path) =>
      FileSystemEntity.typeSync('$path/.git') != .notFound;

  /// Each repo and the day of its newest commit, the newest first.
  Future<List<({String name, String last})>> listing() async {
    if (!root.existsSync()) return const [];
    final found = <({String name, String last})>[];
    await Future.wait([
      for (final child in root.listSync())
        if (_isRepo(child.path))
          () async {
            final name = child.path.split('/').last;
            try {
              final repo = folder(name);
              final last = await _git(repo, ['log', '-1', '--format=%cs']);
              if (last.trim().isNotEmpty) {
                found.add((name: name, last: last.trim()));
              }
            } on Exception catch (error) {
              log('WARNING', 'the repo $name is left out: $error');
            }
          }(),
    ]);
    found.sort((a, b) {
      final byDay = b.last.compareTo(a.last);
      return byDay != 0 ? byDay : compareByCodePoint(b.name, a.name);
    });
    return found.take(_mostRepos).toList();
  }

  static bool _isSecret(String path) => path
      .toLowerCase()
      .split('/')
      .any((part) => _secret.any((form) => fnmatch(part, form)));

  Future<List<String>> _tracked(Directory repo) async {
    final names = (await _git(repo, ['ls-files', '-z'])).split('\x00');
    return [
      for (final name in names)
        if (name.isNotEmpty && !_isSecret(name)) name,
    ]..sort(compareByCodePoint);
  }

  /// The tracked text file [path] of the repo [name].
  Future<String> file(String name, String path) async {
    final repo = folder(name);
    final said = pythonReprOf(path);
    if (!(await _tracked(repo)).contains(path)) {
      throw RepoError('$said is not a readable tracked file of $name');
    }
    final file = File('${repo.path}/$path');
    if (!file.existsSync() ||
        !file.resolveSymbolicLinksSync().startsWith('${repo.path}/')) {
      throw RepoError('$said is not a file inside $name');
    }
    final bytes = file.readAsBytesSync();
    if (bytes.take(4096).contains(0)) throw RepoError('$said is binary');
    return _cut(utf8.decode(bytes, allowMalformed: true));
  }

  /// What [commit] changed in the repo [name], without the secret files.
  Future<String> commit(String name, String commit) async {
    final repo = folder(name);
    if (!_commit.hasMatch(commit)) {
      throw RepoError('${pythonReprOf(commit)} is not a commit hash');
    }
    return _cut(
      await _git(repo, [
        'show', '--stat', '--patch', '--no-color', '--no-ext-diff', //
        '--no-textconv', commit, '--', '.',
        for (final form in _secret) ':(exclude,glob,icase)**/$form',
      ]),
    );
  }

  /// What the writer of a task sees of the repo [name].
  Future<String> snapshot(String name) async {
    final repo = folder(name);
    final log = await _git(repo, [
      'log', '-$_commitsShown', '--format=%h %cs %s', //
    ]);
    final paths = await _tracked(repo);
    final readme = paths
        .where((path) => {'readme.md', 'readme'}.contains(path.toLowerCase()))
        .firstOrNull;
    final more = paths.length > _mostPaths
        ? '\n[... ${paths.length - _mostPaths} more]'
        : '';
    final head = readme == null
        ? '(no README)'
        : firstChars(await file(name, readme), 1500);
    return 'Repo $name\n\nNewest commits:\n${log.trim()}\n\nTracked files:\n'
        '${paths.take(_mostPaths).join('\n')}$more\n\nREADME (start):\n$head';
  }
}
