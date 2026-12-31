part of 'review_screen.dart';

// The wide page's title, the spoken screen label and the card page.
extension on _ReviewScreenState {
  // The scope's name: a module, the gate, a subject; null = every subject.
  String? get _name =>
      widget.module?.title ?? widget.gate?.title ?? widget.subjectTitle;

  // The mode's glyph, then the subject or module name (content) if any.
  Widget _title() {
    final name = _name;
    final scoped =
        widget.module != null || widget.gate != null || widget.subject != null;
    return SpokenLabel(
      semanticLabel: widget.drill
          ? 'Drill'
          : name != null && widget.subject == null
          ? 'Review: $name'
          : scoped
          ? 'Review: ${widget.subjectTitle ?? 'this subject'}'
          : 'Review',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(widget.drill ? Icons.quiz_outlined : Icons.replay),
          if (!widget.drill && name != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Flexible(child: ContentText(name, overflow: TextOverflow.ellipsis)),
          ],
        ],
      ),
    );
  }

  Widget _body(BuildContext context, ReviewSession run) {
    final item = run.current;
    if (item == null && widget.gate != null) {
      // Every gate card passed: back to the Session, which sends Next.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = Navigator.of(context);
        if (mounted && nav.canPop()) nav.pop(true);
      });
      return const SizedBox.shrink();
    }
    if (item == null) {
      return ReviewEnd(
        run,
        module: widget.module != null,
        title: isCompact(context) ? null : _title(),
      );
    }
    final face = CardFace(item.card, revealed: run.revealed);
    final bar = AnswerBar(run, onFlag: () => _flag(run));
    // Nothing on screen names the subject or counts the cards: spoken only.
    final semanticLabel =
        'Review: ${_name ?? item.subjectTitle}, ${run.left} left';
    // Phone: one page, never paged; the card shrinks its text, then
    // scrolls inside itself, if it does not fit (FitCard).
    if (isCompact(context)) {
      return _labelled(
        semanticLabel,
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: FitCard(fitKey: (item.card, run.revealed), child: face),
              ),
              Padding(padding: backGap(context), child: bar),
            ],
          ),
        ),
      );
    }
    return _labelled(
      semanticLabel,
      PageList(
        children: [
          _title(),
          face,
          const SizedBox(height: AppSpacing.md),
          bar,
        ],
      ),
    );
  }

  // The screen's spoken name (TalkBack reads it on entry); the card and
  // the bar keep their own nodes under it.
  Widget _labelled(String label, Widget child) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: child,
  );
}
