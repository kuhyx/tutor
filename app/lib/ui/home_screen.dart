/// Home (curriculum §8): subjects with status/progress, a new subject from
/// free text, due reviews, PC presence, credited x/today's target, new x/10.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/home/remote_bits.dart';
import 'package:tutor/mock/mock_entry.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_line.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/session/fallback_route.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/ui/deep_link.dart';
import 'package:tutor/ui/display_size_dialog.dart';
import 'package:tutor/ui/home_archive.dart';
import 'package:tutor/ui/home_body.dart';
import 'package:tutor/ui/home_icons.dart';
import 'package:tutor/ui/home_menu.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/ui/module_due_sheet.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/not_saved_snack.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/util/refresher.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Home screen.
class HomeScreen extends StatefulWidget {
  /// Creates the screen; [initialRoute] (fixture builds, deep links) is
  /// opened on top once Home is up.
  const new({
    required this.services,
    required this.onSignedOut,
    this.initialRoute,
    this.allowSignOut = !kIsWeb,
    this.track,
    super.key,
  });

  /// Services.
  final TutorServices services;

  /// Called after sign-out.
  final VoidCallback onSignedOut;

  /// A route such as `/plan/car` to open first.
  final String? initialRoute;

  /// Off on the desktop (web) build: it signs in from the PC's server once
  /// per server start, so a sign-out there could not be undone in-app.
  final bool allowSignOut;

  /// The cold start the first load is a part of; null = its own wait.
  final LoadTrack? track;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // The last snapshot stays on screen while a refresh runs (no flash).
  late final _snapshot = Refresher<HomeSnapshot>(
    widget.services.home.load,
    steps: Steps.home,
    first: widget.track,
  );
  late final StreamSubscription<int> _changes;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _opens;
  late final RequestRunner _runner = RequestRunner(widget.services.relay);
  late final _archiver = SubjectArchiver(_s.relay, _snapshot.reload);
  // Finished subjects are hidden on every start (kuhy, 2026-12-06).
  final ValueNotifier<bool> _showCompleted = ValueNotifier(false);

  TutorServices get _s => widget.services;
  PresenceWatcher get _presence => _s.presence;

  @override
  void initState() {
    super.initState();
    // Stream presence only while visible (DOCS-contract §9 budget).
    unawaited(_snapshot.reload());
    // Only while Home is on top: returning to it refreshes anyway (_back),
    // and a reload here re-GETs every subject once rev.catalog moved.
    _changes = _s.rev.catalogChanges.listen((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) _refresh();
    });
    _presence.start();
    final route = widget.initialRoute;
    // The focus check-in is a card on the Focus screen: a click on its
    // notification, or opening the app while it is due, shows that screen.
    _opens = _s.focus.openRequests.listen((_) => _openCheckin(force: true));
    unawaited(
      _s.focus.load().then((_) {
        if (route == null) _openCheckin();
      }),
    );
    _lifecycle = AppLifecycleListener(
      onShow: () {
        _presence.start();
        _openCheckin();
      },
      onHide: () => unawaited(_presence.stop()),
    );
    if (route != null) {
      forgetDeepLink();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(openRoute(context, _s, route).then(_back));
      });
    }
  }

  void _openCheckin({bool force = false}) {
    if (!mounted || _s.focus.onScreen) return;
    if (!force && !_s.focus.checkinDue) return;
    unawaited(openFocus(context, _s).then(_back));
  }

  @override
  void dispose() {
    unawaited(_opens.cancel());
    _lifecycle.dispose();
    unawaited(_changes.cancel());
    _snapshot.dispose();
    unawaited(_presence.stop());
    unawaited(_runner.dispose());
    _archiver.dispose();
    _showCompleted.dispose();
    super.dispose();
  }

  void _refresh() => unawaited(_snapshot.reload());

  // Back on Home from any screen: counters may have moved.
  void _back(Object? _) {
    if (mounted) _refresh();
  }

  Future<void> _signOut() async {
    await _s.auth.signOut();
    widget.onSignedOut();
  }

  Future<void> _newSubject(String text) async {
    final status = await _runner.run(RequestBody.subjectNew(text));
    if (!mounted || status is! RelayDone) return;
    final subject = status.data['subject'];
    _refresh();
    if (subject is String) await openPlan(context, _s, subject).then(_back);
  }

  Future<void> _finish(String subject, {required bool goDeeper}) async {
    final status = await _runner.run(
      RequestBody.subjectFinish(subject, goDeeper: goDeeper),
    );
    if (!mounted || status is! RelayDone) return;
    _refresh();
    if (goDeeper) await openPlan(context, _s, subject).then(_back);
  }

  Future<void> _pick(String subject) async {
    try {
      await setCurrentSubject(_s.outbox, subject);
    } on Object catch (error) {
      // `on Object`: shown, never swallowed; the pick is simply not saved.
      if (mounted) showNotSaved(context, error);
      return;
    }
    _refresh();
  }

  Future<void> _go(Future<void> Function() open) => open().then(_back);

  Future<void> _start(SessionEntry e) =>
      openStart(context, _s, e, today: _snapshot.data.today, runner: _runner);

  /// What acts on the whole page. It stands in the Today card: the phone's
  /// page never scrolls and the wide one ends in a text field, so nothing
  /// may float over either.
  List<Widget> _tools(BuildContext context) => [
    // Focus, SQL and Coach need the PC, as does its heartbeat.
    if (!siteApp) ...[
      ...homeIcons(context, _s, _go),
      PresenceChip(_presence.state),
    ],
    // Phone: no room beside the presence glyph at 1.15 font; in the menu.
    if (!isCompact(context))
      GlyphButton(
        icon: Icons.refresh,
        semanticLabel: 'Refresh',
        tooltip: (l) => l.tooltip_refresh,
        onPressed: _refresh,
      ),
    PopupMenuButton<String>(
      // Spoken only: the framework's own tooltip would paint on hover.
      tooltip: '',
      icon: const Icon(Icons.more_vert, semanticLabel: 'More'),
      onSelected: (v) => switch (v) {
        'drill' => _go(() => openReview(context, _s, drill: true)),
        'mock' => _go(() => openMock(context, _s)),
        'history' => _go(() => openHistory(context, _s)),
        'progress' => _go(() => openProgress(context, _s)),
        'stats' => _go(() => openStats(context, _s)),
        'unlock' => _go(() => openUnlock(context, _s)),
        'editor' => _go(() => openEditor(context, _s)),
        'report' => showReport(context, _s, route: '/'),
        'display' => showDisplaySize(context),
        'refresh' => _refresh(),
        _ => _signOut(),
      },
      itemBuilder: (_) => homeMenuItems(
        compact: isCompact(context),
        signOut: widget.allowSignOut,
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => AppPage(
    body: underPhoneLine(
      _s.phone,
      ListenableBuilder(
        listenable: Listenable.merge([
          _snapshot,
          _archiver.hidden,
          _showCompleted,
        ]),
        builder: (context, _) {
          // A failed load shows an error cue (the loader already falls back
          // to the cache when offline, so what is left is worth reading).
          final error = _snapshot.error;
          // Loading or failed, the ways out of Home stay reachable.
          if (_snapshot.waiting || error != null) {
            return Column(
              children: [
                Wrap(children: _tools(context)),
                Expanded(
                  child: _snapshot.waiting
                      ? StepCenter(_snapshot.track)
                      : Center(
                          child: CueChip(
                            kind: CueKind.error,
                            semanticLabel: 'Could not load: $error',
                          ),
                        ),
                ),
              ],
            );
          }
          return HomeBody(
            tools: _tools(context),
            data: _snapshot.data,
            presence: _presence.state,
            runner: _runner,
            onReview: () => _go(() => openReview(context, _s)),
            onReviewRetained: () =>
                _go(() => openReview(context, _s, retained: true)),
            onDrill: () => _go(() => openReview(context, _s, drill: true)),
            onReviewModule: (m) =>
                _go(() => openReview(context, _s, module: m)),
            onReviewSubject: (id, title) =>
                openDueSheet(context, _s, _snapshot.data, id, title, go: _go),
            onSession: (e) => _go(() => _start(e)),
            onFreeChat: () => _go(() => openFreeChat(context, _s)),
            onPlan: (id) => _go(() => openPlan(context, _s, id)),
            onEdit: (id) => _go(() => openEditor(context, _s, subject: id)),
            onPick: _pick,
            onNewSubject: _newSubject,
            onFinish: _finish,
            archiver: _archiver,
            showCompleted: _showCompleted,
          );
        },
      ),
    ),
  );
}
