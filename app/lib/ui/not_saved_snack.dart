import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/widgets/cue_chip.dart';

/// A plain snack bar with an error cue: [error] kept a change from being
/// saved (Home's subject pick).
void showNotSaved(BuildContext context, Object error) {
  showMark(
    context,
    CueChip(
      kind: CueKind.error,
      semanticLabel: 'Not saved: $error',
      bare: true,
    ),
    error: true,
  );
}
