/// Review's "Struggling with this card?" offer (DOCS-contract-struggle §4):
/// a panel under the queue, never a modal, so ratings and keys go on.
/// "Get help" asks the PC for a struggle session (greyed out "PC offline"
/// while the worker is silent); Dismiss records nothing.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/review/review_session.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/widgets/math_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The offer for [item].
class StruggleOffer extends StatelessWidget {
  /// Creates the panel.
  const new({
    required this.item,
    required this.presence,
    required this.runner,
    required this.onHelp,
    required this.onDismiss,
    super.key,
  });

  /// The struggling card.
  final ReviewItem item;

  /// PC presence ("Get help" needs the worker).
  final ValueNotifier<PcPresence> presence;

  /// Runs the `session_start`; its status shows here.
  final RequestRunner runner;

  /// Get help.
  final VoidCallback onHelp;

  /// Dismiss.
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kPageMaxWidth),
        child: AppCard(
          padding: EdgeInsets.zero,
          margin: const EdgeInsets.all(AppSpacing.md),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SpokenLabel(
                  semanticLabel: 'Struggling with this card?',
                  child: Icon(Icons.support_outlined, size: 32),
                ),
                MathText(item.card.front, style: text.bodySmall),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    ValueListenableBuilder<PcPresence>(
                      valueListenable: presence,
                      builder: (context, value, _) => GlyphButton(
                        icon: value == PcPresence.offline
                            ? Icons.cloud_off
                            : Icons.support_agent,
                        semanticLabel: value == PcPresence.offline
                            ? 'PC offline'
                            : 'Get help',
                        filled: true,
                        onPressed: value == PcPresence.offline ? null : onHelp,
                      ),
                    ),
                    GlyphButton(
                      icon: Icons.close,
                      semanticLabel: 'Dismiss',
                      onPressed: onDismiss,
                    ),
                  ],
                ),
                RequestStatusLine(runner),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
