/// `/practice/<subject>/<module>`, a module's practice: a scenario to decide
/// in, a task on one of kuhy's repos or a runnable lab; kuhy answers and
/// the tutor judges it against the module's sources
/// (tutor/relay/practice.py). Glyphs only; the task and chat are content.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/practice/practice_requests.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/sql/lesson_models.dart';
import 'package:tutor/storage/kept_text.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/practice/practice_parts.dart';
import 'package:tutor/ui/sql/done_listener.dart';
import 'package:tutor/ui/sql/lesson_parts.dart';
import 'package:tutor/ui/sql/problem_cue.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/icon_field.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Opens the practice of [module] of [subject].
Future<void> openPractice(
  BuildContext context,
  TutorServices s,
  String subject,
  String module,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        PracticeScreen(services: s, subject: subject, module: module),
  ),
);

/// The practice screen: kind chips, the task, the lab, the thread.
class PracticeScreen extends StatefulWidget {
  /// Creates the screen and opens a scenario.
  const new({
    required this.services,
    required this.subject,
    required this.module,
    super.key,
  });

  /// Services.
  final TutorServices services;

  /// The subject id.
  final String subject;

  /// Its module id.
  final String module;

  @override
  State<PracticeScreen> createState() => _PracticeState();
}

class _PracticeState extends State<PracticeScreen> {
  late final _open = RequestRunner(widget.services.relay);
  late final _turns = RequestRunner(
    widget.services.relay,
    stallAfter: sessionStallAfter,
  );
  late final _runs = RequestRunner(widget.services.relay);
  late final List<VoidCallback> _stops;
  final _answer = TextEditingController();
  final _attach = TextEditingController();
  final _code = TextEditingController();
  late final _keptAnswer = KeptText(widget.services.kv, _answer);
  late final _keptCode = KeptText(widget.services.kv, _code);
  final _focus = FocusNode();
  final List<Bubble> _thread = [];
  PracticeKind _kind = PracticeKind.scenario;
  PracticeState? _task;
  List<PracticeRepo> _repos = const [];
  String? _unfit;
  PracticeRun? _run;
  String _ranCode = '';
  bool _passed = false;
  int _passedCount = 0;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _stops = [
      listenDone(_open, _onOpened),
      listenDone(_turns, _onTurn),
      listenDone(_runs, _onRun),
    ];
    _openKind(PracticeKind.scenario);
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _keptAnswer.close();
    _keptCode.close();
    _answer.dispose();
    _attach.dispose();
    _code.dispose();
    _focus.dispose();
    unawaited(_open.dispose());
    unawaited(_turns.dispose());
    unawaited(_runs.dispose());
    super.dispose();
  }

  void _openKind(PracticeKind kind, {String? repo, bool fresh = false}) {
    _keptAnswer.leave();
    _keptCode.leave();
    setState(() {
      _kind = kind;
      _task = null;
      _unfit = null;
      _repos = const [];
      _run = null;
      _thread.clear();
    });
    final body = practiceOpen(
      widget.subject,
      widget.module,
      kind,
      repo: repo,
      fresh: fresh,
    );
    unawaited(_open.run(body));
  }

  void _guard(void Function() read) {
    try {
      _problem = null;
      read();
    } on FormatException catch (e) {
      _problem = e.message;
    }
    setState(() {});
  }

  void _onOpened(Map<String, dynamic> data) => _guard(() {
    final o = parsePracticeOpened(data);
    final t = o.state;
    _task = t;
    _repos = t == null ? o.repos : const [];
    _unfit = o.unfit;
    if (t == null) return;
    _thread
      ..clear()
      ..addAll(t.thread);
    unawaited(
      _keptAnswer.open(
        'practice.answer.${t.practiceId}',
        isSent: (kept) => sentIn(t.thread, kept),
      ),
    );
    unawaited(_keptCode.open('practice.code.${t.practiceId}', base: t.code));
    _run = t.lastRun;
    _passed = t.passed;
    _passedCount = t.passedCount;
  });

  void _onTurn(Map<String, dynamic> data) => _guard(() {
    final t = parsePracticeTurn(data);
    if (t.replyMd.isNotEmpty) {
      _thread.add((mine: false, md: t.replyMd, grid: null));
    }
    _passed = t.passed;
    _passedCount = t.passedCount;
    _keptAnswer.settle();
  });

  void _onRun(Map<String, dynamic> data) => _guard(() {
    _run = parsePracticeRun(data);
    _keptCode.settle(_ranCode);
  });

  void _runCode() {
    _ranCode = _code.text;
    unawaited(_runs.run(practiceRun(_task!.practiceId, _ranCode)));
  }

  // The box sends only once a task is open, and only a non-blank answer.
  void _send() {
    final t = _task!;
    final text = _answer.text.trim();
    final attach = _attach.text.trim();
    final body = practiceTurn(
      t.practiceId,
      text,
      repo: t.repo,
      attach: t.kind == PracticeKind.ownCode && attach.isNotEmpty
          ? attach
          : null,
    );
    setState(() => _thread.add((mine: true, md: text, grid: null)));
    _keptAnswer.send();
    _attach.clear();
    unawaited(_turns.run(body));
  }

  @override
  Widget build(BuildContext context) {
    final t = _task;
    return AppPage(
      name: 'Practice',
      body: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: PracticeKindChips(
                  selected: _kind,
                  onSelected: _openKind,
                ),
              ),
              Badge.count(
                key: const ValueKey('practice-passed'),
                count: _passedCount,
                isLabelVisible: _passedCount > 0,
                child: const Icon(
                  Icons.emoji_events_outlined,
                  semanticLabel: 'Passed tasks',
                ),
              ),
              RunnerBuilder(
                _open,
                (_) => GlyphButton(
                  key: const ValueKey('practice-new'),
                  icon: Icons.autorenew,
                  semanticLabel: 'New task',
                  onPressed: t != null && _open.canSend
                      ? () => _openKind(t.kind, repo: t.repo, fresh: true)
                      : null,
                ),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Row(
                  children: [
                    const Icon(Icons.fitness_center, semanticLabel: 'Practice'),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: ContentText(t?.moduleTitle ?? widget.module),
                    ),
                  ],
                ),
                if (_unfit != null)
                  BubbleView((mine: false, md: _unfit, grid: null)),
                PracticeRepoList(
                  _repos,
                  onPick: (r) => _openKind(PracticeKind.ownCode, repo: r),
                ),
                if (t != null) ...[
                  PracticeTaskCard(t.task, passed: _passed, files: t.files),
                  if (t.kind == PracticeKind.lab)
                    PracticeLab(
                      runs: _runs,
                      code: _code,
                      run: _run,
                      onRun: _runCode,
                    ),
                ],
                for (final b in _thread) BubbleView(b),
                if (_problem != null) problemCue(_problem!),
              ],
            ),
          ),
          RequestStatusLine(_open),
          RequestStatusLine(_turns),
          if (t?.kind == PracticeKind.ownCode)
            Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm)
                    .add(backGap(context)),
                child: FieldLabel(
                  semanticLabel: 'Attach a file path or commit',
                  child: TextField(
                    key: const ValueKey('attach'),
                    controller: _attach,
                    decoration: iconDecoration(Icons.attach_file),
                  ),
                ),
              ),
            ),
          RunnerBuilder(
            _turns,
            (context) => Padding(
              padding: backGap(context),
              child: AnswerBox(
                controller: _answer,
                focus: _focus,
                canSend: t != null && _turns.canSend,
                onSend: _send,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
