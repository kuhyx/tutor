import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/mock/mock_session.dart';

/// Between two sections: what is done, what comes next and how long it takes,
/// one button to start it. No clock runs here.
class MockRestView extends StatelessWidget {
  /// Creates the view; [onStart] is null while the request is on its way.
  const new({
    required this.session,
    required this.onStart,
    required this.status,
    super.key,
  });

  /// The test.
  final MockSession session;

  /// Starts the next section's clock.
  final VoidCallback? onStart;

  /// The start request's status line.
  final Widget status;

  Widget _mark(BuildContext context, int i) {
    final next = session.block + 1;
    final (icon, spoken: state) = i < next
        ? (Icons.check_circle, spoken: 'done')
        : i == next
        ? (Icons.play_circle_outline, spoken: 'next')
        : (Icons.circle_outlined, spoken: 'to come');
    return Icon(
      icon,
      key: ValueKey('block-$i-${state.replaceAll(' ', '-')}'),
      size: 32,
      color: i < next
          ? context.statusColors.success
          : i == next
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.outline,
      semanticLabel:
          'Section ${i + 1}, $state, '
          '${session.paper.blocks[i].minutes} minutes',
    );
  }

  @override
  Widget build(BuildContext context) {
    final next = session.block + 1;
    final minutes = session.paper.blocks[next].minutes;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (var i = 0; i < session.paper.blocks.length; i++)
                _mark(context, i),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            '$minutes:00',
            key: const ValueKey('next-minutes'),
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            key: const ValueKey('next-block'),
            onPressed: onStart,
            child: Icon(
              Icons.play_arrow,
              semanticLabel:
                  'Start section ${next + 1} of '
                  '${session.paper.blocks.length}: $minutes minutes',
            ),
          ),
          status,
        ],
      ),
    );
  }
}
