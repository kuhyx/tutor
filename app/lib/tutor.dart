/// The tutor inside another app: `TutorView` is one subject as a page, and
/// `watchSubject` tells how much of it is learned.
///
/// The host brings its own Firebase identifiers (`RelayFirebaseConfig`) and a
/// subject id, which `python -m tutor teach` prints on the PC
/// (DOCS-embed.md).
library;

export 'package:rtdb_relay/rtdb_relay.dart' show RelayFirebaseConfig;
export 'package:tutor/host/subject_progress.dart'
    show SubjectProgress, watchSubject;
export 'package:tutor/ui/tutor_view.dart' show TutorView;
