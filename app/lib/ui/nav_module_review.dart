/// The lock's `/review/<subject>/<module>` route (`nav.openRoute`).
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/ui/nav.dart';

/// Opens the review of [module] of [subject] (the lock's `/review/...`): the
/// module's cards in the due queue now ([moduleDueItems]), the set
/// `review_due.json` counts. With none due, the module's taught cards not yet
/// passed ([moduleItems], due or not): the lock's "unreviewed" cards, usually
/// scheduled for tomorrow, which the plan screen would leave unreachable.
/// With neither (nothing taught, all passed, no cards) or a module the plan
/// lacks, [subject]'s plan instead. An unknown subject stays where it is, as
/// [openLearn].
Future<void> openModuleReview(
  BuildContext context,
  TutorServices s,
  String subject,
  String module,
) async {
  final data = await s.catalog.fetch(subject);
  if (data == null || !context.mounted) return;
  final plan = data.plan?.modules.where((m) => m.id == module).firstOrNull;
  final ref = plan == null ? null : ModuleRef.of(subject, plan);
  final due = ref == null
      ? const <ReviewItem>[]
      : await moduleDueItems(
          catalog: s.catalog,
          events: s.events,
          module: ref,
          now: DateTime.now().toUtc(),
        );
  final notPassed = ref == null || due.isNotEmpty
      ? const <ReviewItem>[]
      : await moduleItems(catalog: s.catalog, events: s.events, module: ref);
  if (!context.mounted) return;
  if (ref == null || (due.isEmpty && notPassed.isEmpty)) {
    await openPlan(context, s, subject);
  } else {
    await openReview(context, s, module: ref, dueOnly: due.isNotEmpty);
  }
}
