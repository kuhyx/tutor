import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/mock/mock_links.dart';
import 'package:tutor/mock/mock_models.dart';
import 'package:tutor/mock/mock_nav_bar.dart';
import 'package:tutor/mock/mock_requests.dart';
import 'package:tutor/mock/mock_rest_view.dart';
import 'package:tutor/mock/mock_result_screen.dart';
import 'package:tutor/mock/mock_session.dart';
import 'package:tutor/mock/mock_task_views.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/ui/sql/done_listener.dart';
import 'package:tutor/widgets/cue_chip.dart';

/// Retry sending (and grading) every this many seconds once time is up.
const _retryEvery = 10;

/// The running test: the section's clock, task chips, the task, Finish; between
/// two sections the resting place.
class MockTestScreen extends StatefulWidget {
  /// Creates the screen over a started [session].
  const new({
    required this.services,
    required this.session,
    required this.links,
    super.key,
  });

  /// Services.
  final TutorServices services;

  /// The test.
  final MockSession session;

  /// Where the result's review buttons go.
  final MockLinks links;

  @override
  State<MockTestScreen> createState() => _MockTestScreenState();
}

class _MockTestScreenState extends State<MockTestScreen> {
  late final _run = RequestRunner(widget.services.relay);
  late final _finish = RequestRunner(widget.services.relay);
  late final _next = RequestRunner(widget.services.relay);
  final _editors = <String, TextEditingController>{};
  final _outs = <String, MockRun>{};
  late final List<VoidCallback> _unlisten;
  late final Timer _tick;
  String _runTask = '';
  bool _ending = false;
  bool _unsent = false;
  bool _notes = true;
  int _secs = 0;

  /// The section already sent off on entering the resting place.
  int _closed = -1;

  MockSession get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.addListener(_redraw);
    _unlisten = [
      listenDone(_run, (d) {
        try {
          setState(() => _outs[_runTask] = parseRun(d));
        } on FormatException {
          setState(() => _outs.remove(_runTask));
        }
      }),
      listenDone(_next, (d) {
        try {
          _s.advance(d);
        } on FormatException {
          return;
        }
        if (_s.result != null) _toResult();
      }),
      listenDone(_finish, (d) {
        _s.finished(d);
        _toResult();
      }),
    ];
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _clock());
    if (_s.resting) {
      unawaited(Future.microtask(_close));
    } else if (_s.remaining == Duration.zero) {
      unawaited(Future.microtask(_end));
    }
  }

  @override
  void dispose() {
    _tick.cancel();
    _s.removeListener(_redraw);
    for (final stop in _unlisten) {
      stop();
    }
    for (final c in _editors.values) {
      c.dispose();
    }
    unawaited(_run.dispose());
    unawaited(_finish.dispose());
    unawaited(_next.dispose());
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _clock() {
    setState(() => _secs++);
    final retry = _secs % _retryEvery == 0;
    if (_s.resting) {
      if (_closed != _s.block || (_unsent && retry)) unawaited(_close());
    } else if (_s.remaining == Duration.zero && retry) {
      unawaited(_end());
    }
  }

  /// Sends the section just left; its answers count by their tap time.
  Future<void> _close() async {
    _closed = _s.block;
    final sent = await _s.settle();
    if (mounted) setState(() => _unsent = !sent);
  }

  void _toResult() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => MockResultScreen(
          services: widget.services,
          session: _s,
          links: widget.links,
        ),
      ),
    );
  }

  Future<void> _end() async {
    if (_ending) return;
    _ending = true;
    final sent = await _s.settle();
    if (!mounted) return;
    setState(() => _unsent = !sent);
    if (sent) await _finish.run(mockFinish(_s.paper.mockId));
    _ending = false;
  }

  /// Asks before giving up what is left of [tasks], showing submitted/all.
  Future<bool> _sure(
    Iterable<MockTask> tasks,
    IconData icon, {
    required String spoken,
  }) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(
          '${tasks.where((t) => _s.isSubmitted(t.id)).length}/${tasks.length}',
        ),
        actions: [
          IconButton(
            key: const ValueKey('cancel'),
            onPressed: () => Navigator.pop(c, false),
            icon: const Icon(Icons.close, semanticLabel: 'Cancel'),
          ),
          IconButton(
            key: const ValueKey('confirm'),
            onPressed: () => Navigator.pop(c, true),
            icon: Icon(icon, semanticLabel: spoken),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  Future<void> _confirm() async {
    if (await _sure(_s.paper.tasks, Icons.flag, spoken: 'Finish')) await _end();
  }

  Future<void> _endBlock() async {
    final tasks = [for (final i in _s.current) _s.paper.tasks[i]];
    if (!await _sure(tasks, Icons.skip_next, spoken: 'End section')) return;
    _s.endBlock();
    await _close();
  }

  TextEditingController _editor(MockTask t) => _editors.putIfAbsent(t.id, () {
    final c = TextEditingController(text: _s.answers[t.id] ?? t.starter);
    c.addListener(() {
      if (c.text != (_s.answers[t.id] ?? t.starter)) {
        _s.update(id: t.id, text: c.text);
      }
    });
    return c;
  });

  String get _clockText {
    final r = _s.remaining;
    final sec = r.inSeconds % 60;
    return '${r.inMinutes}:${sec.toString().padLeft(2, '0')}';
  }

  /// The clock and which section of how many it times.
  Widget get _title {
    if (_s.resting) {
      return const Icon(
        Icons.pause_circle_outline,
        semanticLabel: 'Between sections: no clock runs',
      );
    }
    final clock = Text(_clockText, key: const ValueKey('clock'));
    final blocks = _s.paper.blocks.length;
    if (blocks == 0) return clock;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        clock,
        const SizedBox(width: AppSpacing.md),
        Text(
          '${_s.block + 1}/$blocks',
          key: const ValueKey('block'),
          semanticsLabel: 'Section ${_s.block + 1} of $blocks',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }

  Widget _rest() => Column(
    children: [
      if (_unsent) const Icon(Icons.cloud_off, key: ValueKey('unsent')),
      Expanded(
        child: RunnerBuilder(
          _next,
          (_) => MockRestView(
            session: _s,
            onStart: _next.canSend
                ? () => unawaited(
                    _next.run(mockNext(_s.paper.mockId, _s.block + 1)),
                  )
                : null,
            status: RequestStatusLine(_next),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final resting = _s.resting;
    final task = _s.paper.tasks[_s.index];
    final editor = task.section.typed ? _editor(task) : null;
    final typing =
        isCompact(context) && MediaQuery.viewInsetsOf(context).bottom > 0;
    return AppPage(
      name: 'Mock test',
      body: SafeArea(
        // The clock and the test's two ends share the task chips' row. No
        // button floats here: the editor's own stand at the bottom.
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: AppSpacing.md),
                _title,
                // Phone, typing: the task and its keys get the room; the
                // task chips and notes return with the keyboard down.
                Expanded(
                  child: resting || typing
                      ? const SizedBox.shrink()
                      : MockNavBar(_s),
                ),
                if (!resting && _s.block < _s.paper.blocks.length - 1)
                  IconButton(
                    key: const ValueKey('end-block'),
                    onPressed: _endBlock,
                    icon: const Icon(
                      Icons.skip_next,
                      semanticLabel: 'End section',
                    ),
                  ),
                IconButton(
                  key: const ValueKey('finish'),
                  onPressed: _confirm,
                  icon: const Icon(
                    Icons.flag_outlined,
                    semanticLabel: 'Finish',
                  ),
                ),
              ],
            ),
            if (resting)
              Expanded(child: _rest())
            else ...[
              if (_notes && !typing && _s.paper.notes.isNotEmpty)
                ListTile(
                  // The server's fixed paper notes: spoken only.
                  title: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: CueChip(
                      kind: CueKind.blocked,
                      icon: Icons.info_outline,
                      semanticLabel: _s.paper.notes.join(' '),
                    ),
                  ),
                  trailing: IconButton(
                    key: const ValueKey('notes-close'),
                    onPressed: () => setState(() => _notes = false),
                    icon: const Icon(Icons.close, semanticLabel: 'Dismiss'),
                  ),
                ),
              if (_unsent) const Icon(Icons.cloud_off, key: ValueKey('unsent')),
              RequestStatusLine(_finish),
              Expanded(
                child: mockTaskBody(
                  session: _s,
                  task: task,
                  editor: editor,
                  out: _outs[task.id],
                  runLine: RequestStatusLine(_run),
                  onRun: editor == null
                      ? null
                      : () {
                          _runTask = task.id;
                          unawaited(
                            _run.run(
                              mockRun(_s.paper.mockId, task.id, editor.text),
                            ),
                          );
                        },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
