/// Entry point of the public browser version
/// (`flutter build web -t lib/site/main.dart`).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tutor/site/site_services.dart';
import 'package:tutor/site/site_shell.dart';
import 'package:tutor/storage/kv_open.dart';
import 'package:tutor/ui/ui_zoom.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final kv = await openKv();
  final zoom = UiZoom();
  unawaited(zoom.load(Future.syncValue(kv)));
  final site = await Site.open(kv);
  Timer.periodic(const Duration(seconds: 30), (_) => siteBeat(site.db));
  runApp(SiteShell(site: site, zoom: zoom));
}
