/// The repos for a practice task are read as in Python.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/practice/repos.dart';

import 'difference.dart';
import 'twin.dart';

void main() {
  test('each text is that of Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_repos');
    addTearDown(() => home.deleteSync(recursive: true));
    final root = Directory('${home.path}/src')..createSync();
    final hashes = <String>[];
    Future<String> git(String repo, List<String> words, {int day = 1}) async {
      final done = await Process.run(
        'git',
        [
          '-c', 'user.name=t', '-c', 'user.email=t@example.com', //
          '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
          '-C', '${root.path}/$repo', ...words,
        ],
        environment: {
          'GIT_AUTHOR_DATE': '2026-10-0${day}T12:00:00Z',
          'GIT_COMMITTER_DATE': '2026-10-0${day}T12:00:00Z',
        },
      );
      expect(done.exitCode, 0, reason: '${done.stderr}');
      return '${done.stdout}'.trim();
    }

    for (final (at, repo) in ['one', 'two', 'żuk', 'data-repo'].indexed) {
      Directory('${root.path}/$repo/lib').createSync(recursive: true);
      await git(repo, ['init', '-q']);
      final files = {
        'README.md': 'Żółw 🐢 ' * 2000,
        'lib/a b.dart': 'void main() {}\n',
        'lib/long.txt': '🐢x' * 9000,
        '.env.local': 'KEY=1',
        'lib/My_Secret.txt': 'hidden',
        if (repo == 'two')
          for (var many = 0; many < 310; many++) 'lib/f$many.txt': '$many',
      };
      for (final MapEntry(:key, :value) in files.entries) {
        File('${root.path}/$repo/$key').writeAsStringSync(value);
      }
      File('${root.path}/$repo/image.bin').writeAsBytesSync([1, 0, 2, 255]);
      File('${root.path}/$repo/broken.txt').writeAsBytesSync([65, 255, 66]);
      Link('${root.path}/$repo/out.txt').createSync('/etc/hostname');
      if (repo == 'two') File('${root.path}/two/README.md').deleteSync();
      await git(repo, ['add', '-A']);
      await git(repo, ['commit', '-q', '-m', 'First'], day: 1 + at % 2);
      hashes.add(await git(repo, ['rev-parse', 'HEAD']));
    }
    File('${root.path}/one/untracked.txt').writeAsStringSync('new');
    Directory('${root.path}/plain').createSync();
    Link('${root.path}/linked').createSync('${root.path}/one');
    final data = Directory('${root.path}/data-repo/data')..createSync();
    final calls = [
      for (final repo in [
        'one', 'two', 'żuk', 'data-repo', 'plain', 'linked', '..', 'gone', //
      ]) ...[
        ['snapshot', repo],
        ['commit', repo, hashes.first.substring(0, 9)],
      ],
      for (final path in [
        'README.md', 'lib/a b.dart', 'lib/long.txt', '.env.local', 'out.txt', //
        'lib/My_Secret.txt', 'image.bin', 'broken.txt', 'untracked.txt',
        '../two/lib/f1.txt', "it's.txt",
      ])
        ['file', 'one', path],
      ['commit', 'one', 'HEAD'],
      ['commit', 'two', hashes[1]],
    ];
    final repos = Repos(root, data, log: (_, _) {});
    Future<Object?> said(Future<String> Function() ask) async {
      try {
        return await ask();
      } on RepoError catch (error) {
        return ['refused', error.message];
      }
    }

    final mine = <Object?>[
      [
        for (final repo in await repos.listing()) [repo.name, repo.last],
      ],
      for (final [name, repo, ...rest] in calls)
        await said(
          () => switch (name) {
            'file' => repos.file(repo, rest.single),
            'commit' => repos.commit(repo, rest.single),
            _ => repos.snapshot(repo),
          },
        ),
    ];
    final theirs = await askPython('repos_twin.py', {
      'env': {'TUTOR_PRACTICE_ROOT': root.path, 'TUTOR_DATA': data.path},
      'calls': calls,
    });
    expect(differenceOf(mine, theirs), isNull);
    expect(mine.whereType<String>().length, greaterThan(5));
  });
}
