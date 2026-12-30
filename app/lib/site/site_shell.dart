/// The app with the browser version's own bar under it: add a deck file, and
/// copy the tutor prompt for a chat of the visitor's own.
library;

import 'package:design_system/design_system.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/site/site_services.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/ui_zoom.dart';

/// Picks a deck file; null when the visitor cancels.
typedef PickDeck = Future<({String name, List<int> bytes})?> Function();

// The browser's own file dialog: a widget test cannot open it.
// coverage:ignore-start
Future<({String name, List<int> bytes})?> _pickFile() async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  final file = picked.firstOrNull;
  if (file == null) return null;
  return (name: file.name, bytes: await file.readAsBytes());
}

// coverage:ignore-end

/// The root widget of the site build.
class SiteShell extends StatelessWidget {
  /// Creates the shell; [pick] is for tests.
  const new({required this.site, this.zoom, this.pick, super.key});

  /// The services and database.
  final Site site;

  /// The display size setting.
  final UiZoom? zoom;

  /// The file picker.
  final PickDeck? pick;

  // The bar sits under the app's own navigator, not around a second one: a
  // dialog must find the app's zoom.
  @override
  Widget build(BuildContext context) => TutorApp(
    config: siteConfig,
    open: () async => site.services,
    zoom: zoom,
    frame: (app) => Scaffold(
      // The app inside handles the keyboard itself.
      resizeToAvoidBottomInset: false,
      // The app scales itself to the room above the bar, not to the window.
      body: LayoutBuilder(
        builder: (context, box) => MediaQuery(
          data: MediaQuery.of(context).copyWith(size: box.biggest),
          child: app,
        ),
      ),
      bottomNavigationBar: _SiteBar(site: site, pick: pick ?? _pickFile),
    ),
  );
}

class _SiteBar extends StatelessWidget {
  const new({required this.site, required this.pick});

  final Site site;
  final PickDeck pick;

  void _say(BuildContext context, IconData icon, {required String spoken}) {
    showMark(
      context,
      Icon(icon, semanticLabel: spoken),
      error: icon == Icons.error_outline,
    );
  }

  Future<void> _addDeck(BuildContext context) async {
    final file = await pick();
    if (file == null || !context.mounted) return;
    try {
      site.addDeckBytes(file.bytes, name: file.name);
    } on FormatException catch (e) {
      _say(
        context,
        Icons.error_outline,
        spoken: 'Not a deck file: ${e.message}',
      );
      return;
    }
    _say(context, Icons.check, spoken: 'Deck added');
  }

  Future<void> _copyPrompt(BuildContext context) async {
    final prompt = site.tutor.prompt();
    if (prompt == null) {
      _say(
        context,
        Icons.info_outline,
        spoken: 'Start a session on a card first',
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: prompt));
    if (context.mounted) {
      _say(
        context,
        Icons.check,
        spoken: 'Prompt copied: paste it into your chat',
      );
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: AppSpacing.md,
      children: [
        IconButton(
          icon: const Icon(
            Icons.upload_file,
            semanticLabel: 'Add a deck file (JSON)',
          ),
          onPressed: () => _addDeck(context),
        ),
        IconButton(
          icon: const Icon(
            Icons.content_copy,
            semanticLabel: 'Copy the tutor prompt for your own chat',
          ),
          onPressed: () => _copyPrompt(context),
        ),
      ],
    ),
  );
}
