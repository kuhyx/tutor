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
  if (!siteApp) _entry('mock', Icons.quiz_outlined, 'Mock'),
  _entry('history', Icons.history, 'History'),
  _entry('progress', Icons.show_chart, 'Progress'),
  _entry('stats', Icons.query_stats, 'Statistics'),
  if (!siteApp) _entry('unlock', Icons.lock_clock, 'Unlock'),
  if (!siteApp) _entry('editor', Icons.edit_note, 'Editor'),
  _entry('display', Icons.zoom_in, 'Zoom'),
  if (!siteApp) _entry('report', Icons.bug_report_outlined, 'Report'),
  if (signOut) _entry('signout', Icons.logout, 'Logout'),
];

PopupMenuItem<String> _entry(String value, IconData icon, String label) =>
    PopupMenuItem<String>(
      value: value,
      child: Icon(icon, semanticLabel: label),
    );
