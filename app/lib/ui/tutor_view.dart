/// One subject of the tutor as a page of another app.
library;

import 'dart:async';

import 'package:crdt_sync/crdt_sync.dart'
    show checkSyncNamespace, syncNamespace;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rtdb_relay/rtdb_relay.dart' show RelayFirebaseConfig;
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/sql/data_grid.dart' show kMonoFamily;

/// Shows the plan of one subject; its lessons, cards and reviews open from
/// there. A host pushes it as a page of its own, with no bar around it: the
/// tutor's screens have theirs. "Back" on the plan returns to the host.
///
/// The user signs in and unlocks once per host app: a host that reaches the
/// PC through `relay_http_flutter` has done both already, on the same keys.
class TutorView extends StatefulWidget {
  /// Creates the page of [subject]. Tests inject [open].
  const new({
    required this.config,
    required this.subject,
    @visibleForTesting this.open,
    super.key,
  });

  /// The Firebase identifiers the host was built with.
  final RelayFirebaseConfig config;

  /// The id `python -m tutor teach` printed.
  final String subject;

  /// Opens the services; null = this device's own, once per app run.
  final Future<TutorServices> Function()? open;

  @override
  State<TutorView> createState() => _TutorViewState();
}

class _TutorViewState extends State<TutorView> {
  final _pages = GlobalKey<NavigatorState>();
  late final _config = FirebaseConfig.of(widget.config);
  late final _closed = _BackToHost(_leave);

  // The host's page has nothing under the tutor's first page to show.
  void _leave() {
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _back() async {
    final closedOne = await _pages.currentState?.maybePop() ?? false;
    if (!closedOne) _leave();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (closed, _) {
      if (!closed) unawaited(_back());
    },
    child: TutorApp(
      config: _config,
      open: widget.open ?? () => hostServices(_config),
      initialRoute: '/plan/${widget.subject}',
      host: TutorHost(
        navigator: _pages,
        observer: _closed,
        title: context.findAncestorWidgetOfExactType<Title>()?.title,
      ),
    ),
  );
}

/// Calls [leave] when a closed page uncovers the tutor's first one (Home): the
/// host opened one subject, not the whole tutor. A closed dialog is no page.
class _BackToHost extends NavigatorObserver {
  new(this.leave);

  final VoidCallback leave;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && (previousRoute?.isFirst ?? false)) leave();
  }
}

/// Gives code its typeface: Flutter files a package's fonts under the
/// package's name, and the screens ask for [kMonoFamily] alone.
@visibleForTesting
Future<void> loadCodeFont([AssetBundle? bundle]) async {
  final font = FontLoader(kMonoFamily)
    ..addFont(
      (bundle ?? rootBundle).load(
        'packages/tutor/assets/fonts/RobotoMono-Regular.ttf',
      ),
    );
  try {
    await font.load();
  } on Object catch (e) {
    debugPrint('code font: $e');
  }
}

// coverage:ignore-start
Future<TutorServices>? _kept;

/// The services of this host app: one bundle for the whole app run, as in
/// main.dart. A second one would open its own connections and send the queued
/// writes twice.
Future<TutorServices> hostServices(FirebaseConfig config) async {
  try {
    return await (_kept ??= _openServices(config));
  } on Object {
    _kept = null; // the next visit tries again
    rethrow;
  }
}

Future<TutorServices> _openServices(FirebaseConfig config) async {
  checkSyncNamespace(syncNamespace);
  unawaited(loadCodeFont());
  return await TutorServices.open(config)
    ..history.flushOnShow()
    ..outbox.flushOnShow();
}

// coverage:ignore-end
