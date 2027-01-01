/// A past session, read-only (`static/session.js` showPast): its cards with
/// Mark done / Mark not done, Archive / Unarchive, Repeat (a new session on
/// its first card), Continue (`session_resume`) and, when its card was done
/// in it, Ask a follow-up (`follow_up_box.dart`).
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/history/history.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/follow_up_box.dart';
import 'package:tutor/ui/history_screen.dart';
import 'package:tutor/ui/limit_switch.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/session/blocked_panel.dart';
import 'package:tutor/ui/session/gate_flow.dart';
import 'package:tutor/ui/session/message_tile.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/util/device.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The transcript screen.
class TranscriptScreen extends StatefulWidget {
  /// Creates the screen.
  const new({required this.services, required this.sid, super.key});

  /// Services.
  final TutorServices services;

  /// Session id.
  final String sid;

  @override
  State<TranscriptScreen> createState() => _TranscriptScreenState();
}

class _TranscriptScreenState extends State<TranscriptScreen> {
  late final RequestRunner _runner = RequestRunner(widget.services.relay);
  late LoadTrack _track;
  late Stream<Fetched<(Transcript, HistoryEntry?)>> _data = _load();
  late final VoidCallback _unwatch;

  TutorServices get _s => widget.services;

  @override
  void initState() {
    super.initState();
    // Claude out: the model-free drill takes over.
    _unwatch = switchToDrillOnLimit(this, _s, _runner);
  }

  @override
  void dispose() {
    _unwatch();
    unawaited(_runner.dispose());
    super.dispose();
  }

  Stream<Fetched<(Transcript, HistoryEntry?)>> _load() {
    _track = LoadTrack(Steps.transcript);
    return _track.run(() => _s.history.watchTranscript(widget.sid));
  }

  void _reload() => setState(() => _data = _load());

  // Through the module gate (a gated Repeat opens its review first).
  Future<void> _toSession(RequestBody body) async {
    final status = await throughGate(
      context,
      _s,
      () => _runner.run(body.withDevice(deviceName)),
    );
    if (status is RelayDone && mounted) {
      await openSession(context, _s, replace: true);
    }
  }

  Future<void> _archive(bool archived) async {
    await _s.history.setArchived(widget.sid, archived: archived);
    _reload();
  }

  Future<void> _mark(String subject, String card, bool done) async {
    await _runner.run(RequestBody.cardDone(subject, card, done: done));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => AppPage(
    name: 'Transcript',

    body: StreamBuilder<Fetched<(Transcript, HistoryEntry?)>>(
      stream: _data,
      builder: (context, snap) {
        // Nothing yet, or loading once more after an error.
        if (!snap.hasData && snap.connectionState == ConnectionState.waiting) {
          return StepCenter(_track);
        }
        if (snap.hasError) {
          return PageList(
            children: [
              CueChip(
                kind: CueKind.error,
                semanticLabel: 'Could not load: ${snap.error}',
              ),
            ],
          );
        }
        final data = snap.requireData;
        final (t, entry) = data.value;
        final row = entry?.row;
        final subject = row?.subject ?? t.view.meta?.subject;
        final first = row?.cards.firstOrNull?.id ?? t.view.meta?.card?.id;
        final doneHere =
            (row?.cards.any((c) => c.doneHere) ?? false) ||
            (t.view.meta?.cardDone ?? false);
        final autoArchived = row?.autoArchived ?? false;
        final meta = t.view.meta;
        return PageList(
          children: [
            if (data.offline) const HistoryOfflineCue(),
            Row(
              children: [
                // Read-only: a lock beside the session id (content).
                const SpokenLabel(
                  semanticLabel: 'Read-only',
                  child: Icon(Icons.lock_outline),
                ),
                const SizedBox(width: AppSpacing.sm),
                IdChip(widget.sid),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (t.archived || autoArchived)
                  SpokenLabel(
                    semanticLabel: autoArchived
                        ? 'archived: no reply'
                        : 'archived',
                    child: Icon(
                      autoArchived
                          ? Icons.comments_disabled_outlined
                          : Icons.inventory_2_outlined,
                      color: context.statusColors.warning,
                    ),
                  ),
                if (!autoArchived)
                  GlyphButton(
                    icon: t.archived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                    semanticLabel: t.archived ? 'Unarchive' : 'Archive',
                    onPressed: () => _archive(!t.archived),
                  ),
                if (first != null)
                  GlyphButton(
                    icon: Icons.replay,
                    semanticLabel: 'Repeat',
                    filled: true,
                    onPressed: () => _toSession(
                      RequestBody.sessionStart(subject: subject, card: first),
                    ),
                  ),
                GlyphButton(
                  icon: Icons.play_arrow,
                  semanticLabel: 'Continue',
                  tint: Theme.of(context).colorScheme.primary,
                  onPressed: () =>
                      _toSession(RequestBody.sessionResume(widget.sid)),
                ),
              ],
            ),
            // Follow-ups need the PC's model.
            if (doneHere && !siteApp) ...[
              const SizedBox(height: AppSpacing.sm),
              FollowUpBox(
                sid: widget.sid,
                runner: _runner,
                onAsked: () => openSession(context, _s, replace: true),
              ),
            ],
            // A blocked Repeat (locked) shows its one glyph.
            ValueListenableBuilder<RelayStatus?>(
              valueListenable: _runner.status,
              builder: (context, st, _) => st is RelayFailed && st.blocks
                  ? BlockedPanel(
                      services: _s,
                      blocked: st.blocked!,
                      kind: st.kind,
                      text: st.text,
                      subject: subject,
                      onGate: () {
                        final last = _runner.lastBody;
                        if (last != null) unawaited(_toSession(last));
                      },
                    )
                  : RequestStatusLine(_runner),
            ),
            if (row != null && subject != null)
              for (final c in row.cards)
                CheckboxListTile(
                  value: c.done,
                  title: ContentText(c.front),
                  secondary: c.doneHere
                      ? const SpokenLabel(
                          semanticLabel: 'done in this session',
                          child: Icon(Icons.task_alt),
                        )
                      : null,
                  onChanged: (on) => _mark(subject, c.id, on ?? false),
                ),
            Wrap(
              spacing: AppSpacing.md,
              children: [
                SpokenLabel(
                  semanticLabel: 'Active minutes',
                  child: GlyphStat(
                    Icons.timer_outlined,
                    '${row?.activeMinutes ?? 0}',
                  ),
                ),
                SpokenLabel(
                  semanticLabel: 'Credited minutes',
                  child: GlyphStat(
                    Icons.bolt,
                    '${row?.creditedMinutes ?? meta?.creditedMinutes ?? 0}',
                  ),
                ),
              ],
            ),
            const Divider(),
            for (final m in t.view.messages) MessageTile(message: m.message),
          ],
        );
      },
    ),
  );
}
