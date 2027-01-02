/// Hides a subject, and brings it back.
///
/// Each is one event of the log and nothing else is written. While a subject
/// is hidden nothing teaches or publishes it and none of its cards counts as
/// learned; its files and its history stay, so it comes back as it was.
library;

import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_requests.dart';
import 'package:tutor_server/src/store.dart';

/// Hides the subject of [body]; not [isHidden]: brings it back.
Json archiveSubject(Curriculum all, Json body, {bool isHidden = true}) {
  final subject = subjectIn(body);
  all.subjects.needMeta(subject);
  if (all.archived().contains(subject) != isHidden) {
    all.log.append([
      all.events.archive(subject, all.clock(), isHidden: isHidden),
    ]);
  }
  return {'subject': subject, 'archived': isHidden};
}
