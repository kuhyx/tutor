/// Small widgets every screen shares: page width, links, and (re-exported)
/// the pills and a request's status cue.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/editor/card_rules.dart' show isWebPage;
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:url_launcher/url_launcher.dart';

export 'package:tutor/ui/pills.dart';
export 'package:tutor/ui/request_status.dart';

/// Widest a reading column gets on desktop.
const kPageMaxWidth = 760.0;

bool _floating(BuildContext context) =>
    Scaffold.maybeOf(context)?.widget.floatingActionButton != null;

/// What a list adds at its end on a page with floating buttons, so its last
/// row comes free.
EdgeInsets pageRoom(BuildContext context) =>
    _floating(context) ? AppPage.room : EdgeInsets.zero;

/// Holds a bottom input or button bar beside the floating back button.
EdgeInsetsDirectional backGap(BuildContext context) =>
    EdgeInsetsDirectional.only(
      end: _floating(context) ? AppPage.room.bottom : 0,
    );

/// A centred, width-capped, scrolling column.
class PageList extends StatelessWidget {
  /// Creates the page.
  const new({
    required this.children,
    this.controller,
    this.room = true,
    super.key,
  });

  /// Content; on a phone ([isCompact]) shown a page at a time, never
  /// scrolled.
  final List<Widget> children;

  /// Optional scroll controller.
  final ScrollController? controller;

  /// Whether the list itself ends under the page's floating buttons.
  final bool room;

  @override
  Widget build(BuildContext context) => isCompact(context)
      ? SafeArea(
          top: false,
          child: FitPages(
            padding:
                const EdgeInsets.all(AppSpacing.md) +
                (room ? pageRoom(context) : EdgeInsets.zero),
            children: children,
          ),
        )
      : Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kPageMaxWidth),
            child: ListView(
              controller: controller,
              padding:
                  const EdgeInsets.all(AppSpacing.md) +
                  (room ? pageRoom(context) : EdgeInsets.zero),
              children: children,
            ),
          ),
        );
}

/// Opens [url] in the browser; https only (DOCS-contract §10).
Future<void> openLink(String url) async {
  if (!isWebPage(url)) return;
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// A text link that opens [url]; [label] is content (a host, a licence).
/// Plain text when no browser can show [url] ([isWebPage]).
class LinkText extends StatelessWidget {
  /// Creates the link.
  const new(this.label, this.url, {super.key});

  /// Shown text.
  final String label;

  /// Target.
  final String url;

  @override
  Widget build(BuildContext context) => isWebPage(url)
      ? TextButton(
          onPressed: () => openLink(url),
          child: ContentText(
            label,
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
        )
      : ContentText(label);
}
