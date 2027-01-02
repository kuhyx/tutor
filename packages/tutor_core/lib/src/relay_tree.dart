/// Which nodes of the tutor's tree are sealed (`DOCS-contract.md` §12).
///
/// The app and the server build their layout from these, so a node that one of
/// them writes is always one that the other can open.
library;

/// The root from before the sealing; the sealed tree is `tutor/v1-e2e`.
const treeBase = 'tutor/v1';

/// What stays clear, with all below it: ids, counters and the times of leases.
const treeClear = [
  'meta',
  'rev',
  'migration',
  'requests/*/claim',
  'sessions/*/progress/rid',
];

/// What one writer writes whole, sealed, and the fields each keeps clear: the
/// times that the database itself fills in.
const treeUnits = <String, Set<String>>{
  'live': {},
  'prefs/*': {},
  'stats/*': {},
  'presence/workers/*': {'beat'},
  'presence/clients/*': {'seen'},
  'uploads/*/*': {},
  'requests/*/req': {'created'},
  'requests/*/result': {'at'},
  'sessions/*/meta/*': {},
  'sessions/*/msgs/*': {},
  'sessions/*/receipts/*': {},
  'sessions/*/user/*': {},
  'sessions/*/progress/steps/*': {},
  'sessions/*/progress/draft/*/*': {},
  'session_index/*': {},
  'subjects/*/meta': {},
  'subjects/*/plan': {},
  'subjects/*/cards': {},
  'subjects/*/concepts': {},
  'log/*/*': {},
  'feedback/*': {},
  // Phone mode (DOCS-contract-phone.md): the PC writes profile and taken.
  'phone/profile': {},
  'phone/*/sessions/*/*': {},
  'phone/*/subjects/*/*': {},
  'phone/*/taken/*': {},
};
