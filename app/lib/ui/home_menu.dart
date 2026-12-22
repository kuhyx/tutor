/// Home's overflow menu: each entry is a glyph with a spoken label.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/site_app.dart';

/// The menu entries; [compact] adds Refresh (phone), [signOut] the last one;
/// Drill (Home's Review sits on the page) is the first practice entry.
List<PopupMenuEntry<String>> homeMenuItems({
  required bool compact,
  required bool signOut,
}) => [
  if (compact) _entry('refresh', Icons.refresh, 'Refresh'),
  _entry('drill', Icons.touch_app_outlined, 'Drill'),
  if (!siteApp) _entry('mock', Icons.quiz_outlined, 'Mock test'),
  _entry('history', Icons.history, 'History'),
  _entry('progress', Icons.show_chart, 'Progress'),
  _entry('stats', Icons.query_stats, 'Statistics'),
  if (!siteApp) _entry('unlock', Icons.lock_clock, 'Unlock forecast'),
  if (!siteApp) _entry('editor', Icons.edit_note, 'Edit cards'),
  _entry('display', Icons.zoom_in, 'Display size'),
  if (!siteApp) _entry('report', Icons.bug_report_outlined, 'Report a problem'),
  if (signOut) _entry('signout', Icons.logout, 'Sign out'),
];

PopupMenuItem<String> _entry(String value, IconData icon, String label) =>
    PopupMenuItem<String>(
      value: value,
      child: Icon(icon, semanticLabel: label),
    );
