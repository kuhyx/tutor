/// Root widget: not configured -> sign in -> e2e key -> Home.
library;

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show E2ePassphraseButton;
import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/l10n/gen/app_localizations.dart';
import 'package:tutor/ui/page_load.dart';
import 'package:tutor/ui/route_inbox.dart';
import 'package:tutor/ui/sign_in_screen.dart';
import 'package:tutor/ui/start_screen.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/ui/ui_scale.dart';
import 'package:tutor/ui/ui_zoom.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/text_free_theme.dart';

/// The app's delegates, plus `package:material_ui`'s own Material
/// localizations: crdt_sync_flutter builds the passphrase dialog from that
/// separate Material copy, whose `MaterialLocalizations.of` finds nothing
/// in Flutter's (a fresh phone crashed on the lock, 2026-11-22).
const List<LocalizationsDelegate<dynamic>> localizationsDelegates = [
  ...AppLocalizations.localizationsDelegates,
  mui.DefaultMaterialLocalizations.delegate,
];

/// The app.
class TutorApp extends StatelessWidget {
  /// Creates the app; [open] builds the services once config is complete.
  const new({
    required this.config,
    required this.open,
    this.initialRoute,
    this.zoom,
    this.frame,
    this.host,
    super.key,
  });

  /// Build-time identifiers.
  final FirebaseConfig config;

  /// Opens the services.
  final Future<TutorServices> Function() open;

  /// Route opened over Home once signed in (`ui/nav.dart`).
  final String? initialRoute;

  /// The "Display size" zoom (`main` loads it from this install's store);
  /// null = 100%, unsaved.
  final UiZoom? zoom;

  /// Wraps the scaled app, inside its theme and zoom: the browser version puts
  /// its bar there. Null = the app alone.
  final Widget Function(Widget app)? frame;

  /// Set while another app shows this one (`ui/tutor_view.dart`).
  final TutorHost? host;

  @override
  Widget build(BuildContext context) => MaterialApp(
    // The proper noun: window / tab title. A host's window keeps its own.
    title: host == null ? 'Tutor' : host!.title,
    navigatorKey: host?.navigator,
    navigatorObservers: [?host?.observer],
    // Whether "back" still has a page to close is the host's to say.
    onNavigationNotification: host == null ? null : (_) => false,
    localizationsDelegates: localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: textFreeTheme(buildLightTheme()),
    darkTheme: textFreeTheme(buildDarkTheme()),
    builder: (context, child) => UiZoomHost(
      zoom: zoom,
      child:
          frame?.call(UiScale(child: ClearFocus(child: child!))) ??
          UiScale(child: ClearFocus(child: child!)),
    ),
    home: config.isComplete
        ? _Gate(
            open: open,
            initialRoute: initialRoute,
            // Links to this app reach its own window, never a host's.
            routes: host == null ? null : const Stream.empty(),
          )
        : _Message(
            spoken:
                'This build has no Firebase identifiers '
                '(${config.missing.join(', ')}). Run '
                '`dart run tool/write_firebase_config.dart` in app/ and rebuild.',
          ),
  );
}

/// What the app that shows this one lends it.
class TutorHost {
  /// Creates the link between the two apps.
  const new({required this.navigator, required this.observer, this.title});

  /// The tutor's own pages, so the host's back button can close them.
  final GlobalKey<NavigatorState> navigator;

  /// Hears each closed page of the tutor.
  final NavigatorObserver observer;

  /// The host's window title; null leaves the window's title alone.
  final String? title;
}

class _Gate extends StatefulWidget {
  const new({required this.open, this.initialRoute, this.routes});

  final Future<TutorServices> Function() open;
  final String? initialRoute;
  final Stream<String>? routes;

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  // One wait from the first frame to the first screen, so the bar never
  // starts over in between.
  LoadTrack _track = _first();
  late final Future<TutorServices> _services = _track.run(widget.open);

  // In a browser it began with the page, which showed its own steps.
  static LoadTrack _first() {
    final (:steps, :since) = pageLoad();
    return LoadTrack(Steps.first, before: steps, since: since);
  }

  Future<bool>? _session;

  Future<bool> _hasSession(TutorServices services) => _track.run(() {
    LoadTrack.current?.at(LoadStep.login);
    return services.auth.hasSession();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<TutorServices>(
    future: _services,
    builder: (context, snap) {
      final services = snap.data;
      if (snap.hasError) {
        return _Message(spoken: 'Could not start: ${snap.error}');
      }
      if (services == null) return _Loading(_track);
      return FutureBuilder<bool>(
        future: _session ??= _hasSession(services),
        builder: (context, session) {
          if (!session.hasData) return _Loading(_track);
          void recheck() => setState(() {
            _track = LoadTrack(const [
              LoadStep.login,
              ...Steps.key,
              ...Steps.start,
            ]);
            _session = _hasSession(services);
          });
          return session.data!
              ? E2eUnlock(
                  services: services,
                  track: _track,
                  child: RouteInbox(
                    services: services,
                    routes: widget.routes,
                    child: StartScreen(
                      services: services,
                      track: _track,
                      onSignedOut: recheck,
                      initialRoute: widget.initialRoute,
                    ),
                  ),
                )
              : SignInScreen(services: services, onSignedIn: recheck);
        },
      );
    },
  );
}

/// Shows [child] once the e2e key is open; until then only the lock button
/// (icon only, no text) and a retry: nothing syncs in plaintext meanwhile.
class E2eUnlock extends StatefulWidget {
  /// Creates the gate.
  const new({
    required this.services,
    required this.child,
    this.track,
    super.key,
  });

  /// Whose key to open.
  final TutorServices services;

  /// The wait the unlock is a part of; null = its own.
  final LoadTrack? track;

  /// Shown once unlocked.
  final Widget child;

  @override
  State<E2eUnlock> createState() => _E2eUnlockState();
}

class _E2eUnlockState extends State<E2eUnlock> {
  late LoadTrack _track = widget.track ?? LoadTrack(Steps.key);
  late Future<bool> _open = _track.run(widget.services.e2e.unlock);

  void _retry() => setState(() {
    _track = LoadTrack(Steps.key);
    _open = _track.run(widget.services.e2e.unlock);
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _open,
    builder: (context, snap) {
      if (snap.data ?? false) return widget.child;
      if (snap.connectionState != ConnectionState.done) {
        return _Loading(_track);
      }
      final why = snap.hasError ? '${snap.error}' : widget.services.e2e.reason;
      return Scaffold(
        body: Center(
          child: Semantics(
            label: 'Sync is locked ($why): enter the crdt-sync password',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                E2ePassphraseButton(locked: true, onSaved: _retry),
                const SizedBox(width: AppSpacing.md),
                approvedTooltip(
                  message: AppLocalizations.of(context).tooltip_retry,
                  excludeFromSemantics: true,
                  child: IconButton(
                    icon: const Icon(Icons.refresh, semanticLabel: 'Retry'),
                    onPressed: _retry,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Loading extends StatelessWidget {
  const new(this.track);

  final LoadTrack track;

  @override
  Widget build(BuildContext context) => StepScreen(track);
}

class _Message extends StatelessWidget {
  const new({required this.spoken});

  /// The spoken detail; the screen paints an error cue only.
  final String spoken;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: CueChip(kind: CueKind.error, semanticLabel: spoken),
      ),
    ),
  );
}
