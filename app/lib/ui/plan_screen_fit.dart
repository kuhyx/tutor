part of 'plan_screen.dart';

const Set<SubjectStatus> _pending = {
  SubjectStatus.failed,
  SubjectStatus.drafting,
};

extension on _PlanScreenState {
  Widget _loadError(Object error) => PageList(
    children: [
      CueChip(kind: CueKind.error, semanticLabel: 'Could not load: $error'),
    ],
  );

  Widget _missing() => const PageList(
    children: [
      SizedBox(
        height: 240,
        child: GlyphEmpty(
          icon: Icons.help_outline,
          semanticLabel: 'This subject does not exist (yet).',
        ),
      ),
    ],
  );

  // Drafting failed (its cause's glyph and the worker's reason, painted:
  // kuhy 2026-12-12), or the tutor is still drafting.
  Widget _pendingState(SubjectData data) {
    if (data.meta.status != SubjectStatus.failed) {
      return const SizedBox(
        height: 240,
        child: GlyphEmpty(
          icon: Icons.hourglass_empty,
          semanticLabel:
              'The tutor is drafting the plan. It appears here by itself '
              'when the PC is done.',
        ),
      );
    }
    final error = Theme.of(context).colorScheme.error;
    final why = data.meta.error;
    return GlyphEmpty(
      icon: errorKindIcon(data.meta.errorKind),
      tint: error,
      semanticLabel:
          'Drafting the plan failed. ${why ?? 'Try again from Home.'}',
      stats: [
        if (why != null && why.isNotEmpty)
          ContentText(
            why,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: error),
          ),
      ],
    );
  }

  // Reload card, refresh error, the subject's name (content), its goal,
  // a status glyph and the request's status.
  List<Widget> _header(SubjectData data) {
    final text = Theme.of(context).textTheme;
    return [
      if (_data.hasPending)
        AppCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            title: const Align(
              alignment: AlignmentDirectional.centerStart,
              child: CueChip(
                kind: CueKind.blocked,
                icon: Icons.sync_problem,
                semanticLabel: 'Plan changed — reload',
              ),
            ),
            trailing: GlyphButton(
              icon: Icons.refresh,
              semanticLabel: 'Reload plan',
              onPressed: _data.applyPending,
            ),
          ),
        ),
      if (_data.error != null)
        CueChip(
          kind: CueKind.error,
          semanticLabel: 'Could not refresh: ${_data.error}',
        ),
      ContentText(data.meta.title, style: text.headlineSmall),
      if (goalText(data.meta.goal) case final goal when goal.isNotEmpty)
        ContentText(goal),
      const SizedBox(height: AppSpacing.sm),
      // An active subject's play mark is the button that continues it: in a
      // host app (TutorView) there is no Home to start a lesson from.
      if (data.meta.status == SubjectStatus.active &&
          data.plan != null &&
          !_PlanScreenState._editing(data))
        GlyphButton(
          icon: SessionKind.resume.glyph,
          semanticLabel: SessionKind.resume.semanticLabel,
          tooltip: SessionKind.resume.word,
          filled: true,
          onPressed: () => openSession(
            context,
            widget.services,
            entry: SessionEntry(
              kind: SessionKind.resume,
              subject: data.id,
              resume: true,
            ),
          ),
        )
      else
        SubjectStatusIcon(data.meta.status),
      RequestStatusLine(_runner),
    ];
  }

  Widget _fit(
    SubjectData data,
    Widget list,
    List<Widget> header,
    SubjectProgress? progress,
  ) {
    final plan = data.plan;
    if (plan == null || _PlanScreenState._editing(data)) return list;
    if (_pending.contains(data.meta.status)) return list;
    return planLayout(
      list,
      () => PlanFit(
        header: header,
        plan: plan,
        progress: progress,
        onRetry: () => _send(RequestBody.planApprove(data.id, plan.rev)),
        onReview: (m) => _review(data, m),
        onReviewDue: (m) => _review(data, m, dueOnly: true),
        onPractice: (m) => _practice(data, m),
      ),
    );
  }

  // The tile shows the result; [dueOnly]: only the module's due cards.
  Future<void> _review(SubjectData data, Module m, {bool dueOnly = false}) =>
      openReview(
        context,
        widget.services,
        module: ModuleRef.of(data.id, m),
        dueOnly: dueOnly,
      ).then((_) => _refold());

  Future<void> _practice(SubjectData data, Module m) =>
      openPractice(context, widget.services, data.id, m.id);
}
