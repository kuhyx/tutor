/// The Android status bar (clock, battery): hidden on the phone's full-page
/// screens (Review, Drill) and while the Session keyboard is up; the nav bar
/// always stays (kuhy, 2026-11-10, 2026-12-10).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tutor/ui/layout.dart';

/// Shows ([show]) or hides the status bar; the nav bar is kept either way.
Future<void> setStatusBar({required bool show}) => show
    ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
    : SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const [SystemUiOverlay.bottom],
      );

/// Hides the status bar while [child] is on top and the screen is a phone's
/// ([isCompact]); it comes back when the screen goes or turns wide.
class StatusBarHidden extends StatefulWidget {
  /// Creates the scope.
  const new({required this.child, super.key});

  /// The screen.
  final Widget child;

  @override
  State<StatusBarHidden> createState() => _StatusBarHiddenState();
}

class _StatusBarHiddenState extends State<StatusBarHidden> {
  bool _hidden = false;
  bool _current = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context); // a rotation re-checks isCompact
    final current = ModalRoute.isCurrentOf(context) ?? true;
    // Back on top: a screen opened over this one (a Session) may have
    // shown the bar again.
    final back = current && !_current;
    _current = current;
    if (!current) return;
    final hide = isCompact(context);
    if (hide == _hidden && !(back && hide)) return;
    _hidden = hide;
    unawaited(setStatusBar(show: !hide));
  }

  @override
  void dispose() {
    if (_hidden) unawaited(setStatusBar(show: true));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
