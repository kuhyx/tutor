/// What the clock of a session reads and gives: when a reply or an answer
/// counts as given, and the minute that it earns.
library;

/// How many seconds back the first press of Send may date a reply.
const sendGrace = 300.0;

/// How old an answer may be, in seconds, and still back focus time.
const double activityMaxAge = 48 * 3600;

double _within(double most, double received, double? sentAt) =>
    sentAt != null && received - sentAt >= 0 && received - sentAt <= most
    ? sentAt
    : received;

/// When a reply was sent: the first press of Send, if that is not long ago.
double replyTime(double received, double? sentAt) =>
    _within(sendGrace, received, sentAt);

/// When an answer was given, for the focus time that it backs.
///
/// An answer without a network backs the time it was given, not that of the
/// sync. A clock that is ahead of the server never gives a time to come.
double activityTime(double received, double? sentAt) =>
    _within(activityMaxAge, received, sentAt);

/// One more active minute, ready for its credit.
///
/// `block` is its number in the session, from 1. `activeSeconds` is all active
/// time of the session when it was earned, `endedAt` the time of the event that
/// earned it. The checks are those of the session so far.
typedef BlockReady = ({
  int block,
  double activeSeconds,
  double endedAt,
  int checksPassed,
  int checksTotal,
});
