/// Says on screen that the phone serves, or why it cannot.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/phone/phone_mode.dart';

/// Said while the phone answers.
const phoneServesText = 'The phone answers: the PC is unreachable';

/// The words for a problem [code]: what to do about it.
String phoneProblemText(String code) => switch (code) {
  'not_set_up' =>
    'Phone tutor not set up: open Claude Phone and finish the setup',
  'not_logged_in' =>
    'Claude on the phone is signed out: sign in inside Claude Phone',
  'not_allowed' =>
    'Claude Phone refused this app: install both from the same release',
  'limit' => 'Claude on the phone is at its limit: try again later',
  'offline' =>
    'The phone is offline: connect once so Claude Phone can finish its setup',
  'no_local_model' =>
    'No model on the phone: download it in Claude Phone on Wi-Fi',
  'busy_update' => 'Claude Phone is updating: try again in a few minutes',
  _ =>
    'The tutor on the phone did not start: open Claude Phone, then try again',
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
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Text(
          code == null ? phoneServesText : phoneProblemText(code),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppTextSize.caption,
            color: code == null
                ? Theme.of(context).colorScheme.onSurfaceVariant
                : AppPalette.warning,
          ),
        ),
      );
    },
  );
}
