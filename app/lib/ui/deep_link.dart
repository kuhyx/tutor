/// Deep links of the desktop (web) build: `…/app/#/focus?start=1` opens the
/// focus screen (`ui/nav.dart` routes), written by `focus_project.open`.
library;

export 'deep_link_io.dart' if (dart.library.js_interop) 'deep_link_web.dart';

/// The route [uri]'s fragment names (`/focus?start=1`), or null.
String? routeFromUri(Uri uri) {
  final fragment = uri.fragment;
  return fragment.startsWith('/') && fragment.length > 1 ? fragment : null;
}

/// The route a `kuhytutor://learn|review|rework|edit|plan/...` link opens (Android,
/// `deep_link_io`): `/` + host + path, e.g. `/learn/<subject>/<module>`;
/// any other scheme, host or an empty path is null.
String? routeFromAppLink(Uri uri) {
  const hosts = {'learn', 'review', 'rework', 'edit', 'plan'};
  if (uri.scheme != 'kuhytutor' || !hosts.contains(uri.host)) return null;
  return uri.path.length > 1 ? '/${uri.host}${uri.path}' : null;
}

/// Whether a new window's `learn <route>` offer is one an open window takes:
/// the lock's `/learn/...`, `/review/...`, `/rework/...`, `/edit/...` and
/// `/plan/...` (`web/index.html` offers them).
bool handedOffer(String offer) => const [
  'learn /learn/',
  'learn /review/',
  'learn /rework/',
  'learn /edit/',
  'learn /plan/',
].any(offer.startsWith);
