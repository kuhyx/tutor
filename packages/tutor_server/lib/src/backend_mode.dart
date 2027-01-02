/// Whether the running request drives a session with a free model.
///
/// The relay says it once, around the request, and all that the request starts
/// can ask for it. Such a session never records an outage of Claude, never
/// opens a card for a check, and marks each card that it ends `unchecked`.
library;

import 'dart:async';

/// Whether the current request runs on the free backend.
bool get isFreeBackend => Zone.current[#tutorFreeBackend] == true;

/// Runs [body] as a request on the free backend, or not.
T onBackend<T>(T Function() body, {required bool isFree}) =>
    runZoned(body, zoneValues: {#tutorFreeBackend: isFree});
