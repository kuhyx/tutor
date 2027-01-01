/// Says on screen that the phone serves, or why it cannot.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/phone/phone_mode.dart';

/// Said while the phone answers (behind a cloud-off glyph).
const phoneServesText = 'Phone';

/// The words for a problem [code]: what to do in the Claude Phone app.
String phoneProblemText(String code) => switch (code) {
  'not_set_up' => 'Claude Phone: setup',
  'not_logged_in' => 'Claude Phone: sign-in',
  'not_allowed' => 'Claude Phone: reinstall',
  'limit' => 'Claude Phone: limit',
  'offline' => 'Claude Phone: offline',
  'no_local_model' => 'Claude Phone: download',
  'busy_update' => 'Claude Phone: updating',
  _ => 'Claude Phone: open',
};

/// [body] under the phone's line, when the app has a phone side.
Widget underPhoneLine(PhoneMode? phone, Widget body) => phone == null
    ? body
    : Column(
        children: [
          PhoneLine(phone),
          Expanded(child: body),
        ],
      );

/// One small line; nothing while the PC serves and nothing is wrong.
class PhoneLine extends StatelessWidget {
  /// Creates it.
  const new(this.mode, {super.key});

  /// Who serves.
  final PhoneMode mode;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([mode.side, mode.problem]),
    builder: (context, _) {
      final code = mode.problem.value;
      if (code == null && mode.side.value == PhoneSide.pc) {
        return const SizedBox.shrink();
      }
      final color = code == null
          ? Theme.of(context).colorScheme.onSurfaceVariant
          : context.statusColors.warning;
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: AppSpacing.sm,
          children: [
            Icon(
              code == null ? Icons.cloud_off : Icons.phonelink_erase,
              size: AppTextSize.label,
              color: color,
            ),
            Flexible(
              child: Text(
                code == null ? phoneServesText : phoneProblemText(code),
                style: TextStyle(fontSize: AppTextSize.caption, color: color),
              ),
            ),
          ],
        ),
      );
    },
  );
}
