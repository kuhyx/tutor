import 'dart:async';

import 'package:crdt_sync/crdt_sync.dart'
    show checkSyncNamespace, syncNamespace;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/login_mirror_startup.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/focus/android_checkin_notifier.dart';
import 'package:tutor/focus/web_checkin.dart';
import 'package:tutor/storage/kv_open.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/deep_link.dart';
import 'package:tutor/ui/ui_zoom.dart';

// The entry point is the one line flutter_test cannot run; everything it
// builds is TutorApp / TutorServices, both tested.
// coverage:ignore-start
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Restore sync login from shared storage (survives uninstall).
  await restoreSyncLogin();
  // Fail closed on a bad SYNC_NAMESPACE before any screen or request.
  checkSyncNamespace(syncNamespace);
  // Loaded beside the services, not inside them: the zoom applies from the
  // sign-in screen on.
  final zoom = UiZoom();
  unawaited(zoom.load(openKv()));
  // The address bar's fragment on the web, the launch link on Android.
  final route = await initialRoute();
  // C4: a later `/learn/...` launch hands its route here (web/index.html).
  joinWindows();
  runApp(
    TutorApp(
      config: FirebaseConfig.compiled,
      open: () =>
          TutorServices.open(
            FirebaseConfig.compiled,
            // The desktop (web) build adopts the PC's session from its server.
            wrapperBase: kIsWeb ? Uri.base : null,
            checkinNotifier: kIsWeb
                ? createWebCheckinNotifier()
                : platformCheckinNotifier(),
            // Back in the app: writes queued offline are pushed.
          ).then(
            (s) => s
              ..history.flushOnShow()
              ..outbox.flushOnShow(),
          ),
      zoom: zoom,
      initialRoute: route,
    ),
  );
}
// coverage:ignore-end
