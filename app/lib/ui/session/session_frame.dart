/// The Session screen's page: the chat and the card panel or pane, with a
/// wheel that scrolls the chat.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/session.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/session/leetcode_label.dart';
import 'package:tutor/ui/session/leetcode_stats.dart';
import 'package:tutor/ui/session/session_bar.dart';
import 'package:tutor/ui/session/session_chrome.dart';
import 'package:tutor/ui/session/session_header.dart';
import 'package:tutor/ui/session/session_layout.dart';
import 'package:tutor/ui/session/session_side.dart';

/// The Session screen's page around [chat] and [side].
class SessionFrame extends StatelessWidget {
  /// Creates the frame; [wide] and [desk] come from the window's [width].
  const new({
    required this.wide,
    required this.desk,
    required this.width,
    required this.title,
    required this.meta,
    required this.sid,
    required this.today,
    required this.now,
    required this.card,
    required this.mastered,
    required this.scroll,
    required this.chat,
    required this.side,
    super.key,
  });

  /// The card panel sits beside the chat (else a button opens it).
  final bool wide;

  /// Wide on a desktop: the card pane holds the actions and stats.
  final bool desk;

  /// The window's width.
  final double width;

  /// The subject's name (content); none before it loads.
  final String? title;

  /// The session on screen (the pane's stats and card).
  final SessionMeta? meta;

  /// The session on screen (its id can be copied).
  final String? sid;

  /// The day's totals (the stats).
  final Today? today;

  /// Clock for the stats.
  final DateTime Function()? now;

  /// The card actions (the desktop pane).
  final CardActions card;

  /// The concepts the Known glyph lists.
  final List<String> mastered;

  /// The chat's scroll, driven by a wheel anywhere.
  final ScrollController scroll;

  /// The chat column.
  final Widget chat;

  /// The card panel: a sheet, or beside the chat on a phone on its side.
  final SessionSide side;

  @override
  Widget build(BuildContext context) {
    final m = meta;
    final id = sid;
    return AppPage(
      name: title ?? 'Session',
      // A wheel anywhere, the empty margins too, scrolls the chat.
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: (e) => forwardWheel(scroll, e, reversed: !desk),
        child: SessionBody(
          wide: wide,
          width: width,
          chat: chat,
          fixedSide: desk ? kCardPaneWidth : null,
          side: desk
              ? Builder(
                  builder: (context) => SessionCardPane(
                    meta: m,
                    title: sessionTitle(m, title),
                    stats: m == null
                        ? null
                        : SessionHeader(
                            meta: m,
                            today: today,
                            nowMs:
                                (now ?? DateTime.now)().millisecondsSinceEpoch,
                            live: !m.stopped,
                            padded: false,
                          ),
                    actions: [
                      ...card.glyphs(context),
                      knownGlyph(mastered),
                      if (id != null) copySidButton(id),
                    ],
                  ),
                )
              : side,
        ),
      ),
    );
  }
}

/// The title of the session on screen: a theory lesson's is its unit, under
/// a pencil. Null before the [subject] is known.
Widget? sessionTitle(SessionMeta? meta, String? subject) {
  final lc = meta?.leetcode;
  final title = lc?.unit ?? subject;
  if (title == null) return null;
  return SessionTitle(
    title,
    lead: lc == null ? null : kUnitIcon,
    spoken: lc == null ? null : leetcodeLines(lc).unit,
  );
}
