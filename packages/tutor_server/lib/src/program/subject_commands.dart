/// The commands that change a subject.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_renewal.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/draw_cards.dart';
import 'package:tutor_server/src/program/tutor_command.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session_history.dart';
import 'package:tutor_server/src/subject_archive.dart';
import 'package:tutor_server/src/subject_merger.dart';
import 'package:tutor_server/src/subject_reshaper.dart';
import 'package:tutor_server/src/subject_store.dart';

/// `subject archive|unarchive ID`.
class SubjectCommand extends TutorCommand {
  /// At [place].
  new(super.place);

  @override
  String get name => 'subject';

  @override
  String get description => 'Hide a subject (archive ID), or undo it.';

  @override
  String get invocation => 'tutor subject archive|unarchive ID';

  @override
  (int, int) get words => (2, 2);

  @override
  Future<int> act() async {
    final [action, subject] = rest;
    final isHidden = switch (action) {
      'archive' => true,
      'unarchive' => false,
      _ => usageException('not archive or unarchive: $action'),
    };
    final done = archiveSubject(parts.all, {
      'subject': subject,
    }, isHidden: isHidden);
    say(pythonJsonEncode(done));
    return 0;
  }
}

/// `regenerate SUBJECT MODULE`.
class RegenerateCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser.addFlag(
      'now',
      negatable: false,
      help: 'write the new cards here, not in the server',
    );
  }

  @override
  String get name => 'regenerate';

  @override
  String get description =>
      'Suspend the cards of a module that are off topic, and draft others.';

  @override
  String get invocation => 'tutor regenerate SUBJECT MODULE';

  @override
  (int, int) get words => (2, 2);

  @override
  Future<int> act() async {
    final [subject, module] = rest;
    final done = await renewCards(parts.all, subject, module);
    say(
      pythonJsonEncode(
        {
          ...done,
          if (isSet('now'))
            'generate': await parts.maker.generate(subject, module),
        },
        indent: 1,
        ascii: false,
      ),
    );
    return 0;
  }
}

/// `merge-subjects --into ID --title T SRC...`.
class MergeCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser
      ..addOption(
        'into',
        mandatory: true,
        help: 'a new id, or that of a source: it absorbs the others',
      )
      ..addOption('title', mandatory: true, help: 'the title of the new one')
      ..addOption('goal', defaultsTo: '', help: 'instead of the titles')
      ..addFlag('dry-run', negatable: false, help: 'print, write nothing');
  }

  @override
  String get name => 'merge-subjects';

  @override
  String get description => 'Merge whole subjects into one.';

  @override
  String get invocation => 'tutor merge-subjects --into ID --title T SRC...';

  @override
  (int, int) get words => (1, 1000);

  File? _openOn(String subject) => openTranscript(
    parts.store,
    subject,
    done: SubjectSource(parts.store, parts.all, subject).done(),
    warn: parts.warn,
  );

  @override
  Future<int> act() async {
    SubjectMerger(parts.all, openSession: _openOn)
        .merge(
          rest,
          into: textOf('into')!,
          title: textOf('title')!,
          goal: textOf('goal')!,
          isDry: isSet('dry-run'),
        )
        .forEach(say);
    return 0;
  }
}

/// `reshape-subject ID --plan FILE`.
class ReshapeCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser
      ..addOption('plan', mandatory: true, help: 'the file with the modules')
      ..addOption('cards-from', help: 'a data folder with drafted cards')
      ..addFlag('dry-run', negatable: false, help: 'print, write nothing');
  }

  @override
  String get name => 'reshape-subject';

  @override
  String get description => 'Give a subject other modules with the same cards.';

  @override
  String get invocation => 'tutor reshape-subject ID --plan FILE';

  @override
  (int, int) get words => (1, 1);

  @override
  Future<int> act() async {
    final copy = textOf('cards-from');
    final lines = await reshapeSubject(
      parts.all,
      rest.single,
      File(textOf('plan')!),
      copy: copy == null
          ? null
          : SubjectStore(Directory(copy), warn: parts.warn),
      isDry: isSet('dry-run'),
    );
    lines.forEach(say);
    return 0;
  }
}

/// `coverage SUBJECT [MODULE]`.
class CoverageCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser.addFlag(
      'prune',
      negatable: false,
      help: 'suspend the earlier untaught cards that no family names',
    );
  }

  @override
  String get name => 'coverage';

  @override
  String get description => 'Show which problems the cards of a module cover.';

  @override
  String get invocation => 'tutor coverage SUBJECT [MODULE]';

  @override
  (int, int) get words => (1, 2);

  @override
  Future<int> act() async {
    final subject = rest.first;
    final module = rest.elementAtOrNull(1);
    if (isSet('prune')) {
      if (module == null) usageException('--prune needs MODULE');
      final gone = pruneCards(parts.all, subject, module);
      say('$module: suspended ${gone.length} card(s): ${gone.join(', ')}');
    }
    CoverageReports(parts.all.subjects).lines(subject, module).forEach(say);
    return 0;
  }
}

/// `draw-cards`.
class DrawCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser
      ..addOption('subject', help: 'only this subject')
      ..addOption('ids', defaultsTo: '', help: 'only these cards: a,b,c')
      ..addOption('limit', defaultsTo: '0', help: 'at most so many cards')
      ..addOption('jobs', defaultsTo: '3', help: 'so many calls at once')
      ..addFlag('redo', negatable: false, help: 'also those with a drawing')
      ..addFlag('new', negatable: false, help: 'only those never asked for')
      ..addFlag('dry-run', negatable: false, help: 'only print');
  }

  @override
  String get name => 'draw-cards';

  @override
  String get description => 'Make a drawing for each card that has none.';

  @override
  Future<int> act() async {
    final options = DrawOptions(
      subject: textOf('subject'),
      ids: {
        for (final id in textOf('ids')!.split(','))
          if (id.trim() case final said when said.isNotEmpty) said,
      },
      limit: numberOf('limit'),
      jobs: numberOf('jobs'),
      withDrawn: isSet('redo'),
      onlyNew: isSet('new'),
      isDry: isSet('dry-run'),
    );
    try {
      return await CardDrawer(parts.all, say: say).run(options);
    } on RequestError catch (error) {
      parts.warn('stopped: ${error.message}');
      return 2;
    }
  }
}
