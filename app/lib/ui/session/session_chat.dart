/// The Session's chat column: status line with paused/stalled marks, the
/// messages, the pending learner bubble and busy phase, then Card done
/// (Next card / Stop here) above the composer, or Start.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/phone/phone_line.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/session/answers.dart';
import 'package:tutor/session/session_feed.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/session/composer.dart';
import 'package:tutor/ui/session/last_message.dart';
import 'package:tutor/ui/session/session_bits.dart';
import 'package:tutor/ui/session/session_header.dart';
import 'package:tutor/ui/session/session_turns.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The chat column.
class SessionChat extends StatefulWidget {
  /// Creates the column.
  const new({
    required this.services,
    required this.feed,
    required this.view,
    required this.today,
    required this.runner,
    required this.scroll,
    required this.now,
    required this.onRun,
    required this.onStart,
    required this.onSend,
    this.onGate,
    this.refused = 0,
    this.subject,
    this.phone = false,
    this.keyboard = false,
    this.desk = false,
    this.title,
    this.onSide,
    super.key,
  });

  /// The title leading the stats row; null where the panel beside shows it.
  final Widget? title;

  /// Opens the card panel where it is not beside the chat.
  final VoidCallback? onSide;

  /// Wide desktop window: the stats are in the card pane (no row here), the
  /// latest turn starts at the top, and the answer panel is pinned at
  /// the bottom, whole (kuhy, 2026-11-22: the input never moves).
  final bool desk;

  /// Reopens the module gate's review (its glyph).
  final VoidCallback? onGate;

  /// Next presses refused with nothing to do ([CardEnd] shakes).
  final int refused;

  /// The screen's subject (when no session shows yet).
  final String? subject;

  /// Services.
  final TutorServices services;

  /// The feed (for "loaded").
  final SessionFeed feed;

  /// Session on screen.
  final SessionView? view;

  /// `stats.today` for the header (null until read).
  final Today? today;

  /// Request runner.
  final RequestRunner runner;

  /// Chat scroller.
  final ScrollController scroll;

  /// Clock.
  final DateTime Function() now;

  /// Runs a request.
  final Future<RelayStatus> Function(RequestBody body) onRun;

  /// Start session (or continue the subject's open one).
  final VoidCallback onStart;

  /// Sends a learner message.
  final Future<bool> Function(String sid, String text) onSend;

  /// The Android app (step-through composer).
  final bool phone;

  /// The phone keyboard is open: no header lines; over question boxes the
  /// feed is just the latest tutor message (text and pictures, scrolling),
  /// over a plain box that message folded to its last line.
  final bool keyboard;

  @override
  State<SessionChat> createState() => _SessionChatState();
}

class _SessionChatState extends State<SessionChat> {
  int _count = -1;
  final _pages = FitPageController();

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  bool? _keyboard;

  // New messages scroll to the bottom (offset 0: the list is reversed).
  // The phone keyboard opening or shutting re-pages the chat: show the
  // last page, where the latest turn (collapsed to its ask) sits.
  void _follow(int count) {
    if (count == _count && widget.keyboard == _keyboard) return;
    _count = count;
    _keyboard = widget.keyboard;
    _pages.toLast();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = widget.scroll;
      if (s.hasClients) s.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final meta = view?.meta;
    final live = meta != null && !meta.stopped;
    final busy = meta?.busy;
    final messages = view?.messages ?? const <KeyedMessage>[];
    final last = view?.last;
    final boxes =
        live &&
        last != null &&
        last.message.role == 'tutor' &&
        askedOf(last.message).isNotEmpty;
    _follow(messages.length + (busy == null ? 0 : 1));
    final empty = view == null || (messages.isEmpty && busy == null);
    final runner = widget.runner;
    // Nothing shown yet but something is coming: a request or a first turn.
    final waiting = runner.busy
        ? runner.track
        : (view == null ? !widget.feed.loaded.value : !(meta?.stopped ?? false))
        ? widget.feed.track
        : null;
    // Phone keyboard up over question boxes: the feed is the latest tutor
    // message alone, above the question and a small box (kuhy, 2026-11-16).
    // A plain box keeps the folded last line: it is the ask.
    final typing = widget.keyboard && boxes;
    // The chat shows how far the screen's own request is: one bar, not two.
    final ours = busy != null && busy.rid == runner.rid;
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NotLiveStatus(
          services: widget.services,
          runner: widget.runner,
          view: view,
          subject: meta?.subject ?? widget.subject,
          onRun: widget.onRun,
          onGate: widget.onGate,
          steps: typing || !(empty || ours),
        ),
        // Card done: Next card / Stop here, and the composer
        // stays for follow-up questions (kuhy, 2026-10-20).
        if (live && meta.cardDone)
          CardEnd(
            onNext: () => widget.onRun(RequestBody.next(view!.sid)),
            onStop: () => widget.onRun(RequestBody.stop(view!.sid)),
            refused: widget.refused,
          ),
        if (live)
          Composer(
            sid: view!.sid,
            latest: last,
            kv: widget.services.kv,
            // A lost reply must not block Send forever: once the
            // runner is stalled the learner may send again.
            enabled:
                widget.runner.stalled.value ||
                (busy == null && !widget.runner.busy),
            onSend: (t) => widget.onSend(view.sid, t),
            phone: widget.phone,
            keyboard: widget.keyboard,
            // The flag on a question reports the tutor message it asks.
            onReport: siteApp || last == null
                ? null
                : () => showReport(
                    context,
                    widget.services,
                    route: '/session',
                    session: view.sid,
                    msg: last.key,
                  ),
          )
        // A block's call to action replaces Start (same result).
        else if (!(widget.runner.status.value?.blocks ?? false))
          StartButton(onStart: widget.onStart),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          if (meta != null && !widget.desk)
            SessionHeader(
              title: widget.title,
              trailing: widget.onSide == null
                  ? null
                  : GlyphButton(
                      icon: Icons.info_outline,
                      semanticLabel: 'Card and progress',
                      onPressed: widget.onSide,
                    ),
              meta: meta,
              today: widget.today,
              nowMs: widget.now().millisecondsSinceEpoch,
              live: live,
              compact: widget.keyboard,
            ),
          PcOfflineBanner(widget.services.presence.state),
          if (widget.services.phone case final phone?) PhoneLine(phone),
          Expanded(
            child: typing
                ? LastMessage(last.message)
                : empty
                ? NoChat(track: waiting)
                : SelectionArea(
                    child: ChatTurns(
                      messages: messages,
                      boxes: boxes,
                      busy: busy,
                      track: ours && runner.busy ? runner.track : null,
                      view: view,
                      services: widget.services,
                      keyboard: widget.keyboard,
                      pages: _pages,
                      scroll: widget.scroll,
                      desk: widget.desk,
                    ),
                  ),
          ),
          const Divider(height: 1),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * _share),
            child: Builder(
              builder: (context) => Padding(
                // The pane beside takes the back button on a wide desktop.
                padding: widget.desk
                    ? EdgeInsetsDirectional.zero
                    : backGap(context),
                child: sessionPanel(
                  phone: widget.phone,
                  dense: widget.keyboard,
                  panel,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // The height share the composer may take (the chat stays the scroller).
  // The wide desktop's panel holds Q1-Q3 whole (no scroll inside it); the
  // reply above it scrolls instead.
  double get _share =>
      widget.keyboard ? 0.7 : (widget.phone ? 0.5 : (widget.desk ? 0.8 : 0.4));
}
