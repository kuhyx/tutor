import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/focus/focus_models.dart';
import 'package:tutor/l10n/gen/app_localizations.dart';
import 'package:tutor/widgets/content_text.dart';

/// `mm:ss` of [d].
String focusClock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
}

/// The gates the project turns off, then those it keeps, as chips.
class FocusGates extends StatelessWidget {
  /// Creates the chips for [status].
  const new(this.status, {super.key});

  /// Today's project and the gate list.
  final FocusStatus status;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      alignment: WrapAlignment.center,
      children: [
        for (final label in gateLabels(status, off: true))
          ContentScope(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs,
              children: [
                const Icon(Icons.block, size: 16),
                Flexible(child: Text(label)),
              ],
            ),
          ),
        for (final label in gateLabels(status, off: false))
          ContentScope(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs,
              children: [
                const Icon(Icons.check, size: 16),
                Flexible(child: Text(label)),
              ],
            ),
          ),
      ],
    );
  }
}

/// A date shown as a field; [onTap] picks it (null: locked).
class DateField extends StatelessWidget {
  /// Creates the field.
  const new(this.label, this.text, {required this.onTap, super.key});

  /// Field label.
  final String label;

  /// The date, as shown.
  final String text;

  /// Opens the picker.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      // one-look: the tap target of a field drawn by the theme
      AppTap(
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: const Icon(Icons.event),
          ),
          child: Text(text),
        ),
      );
}

/// A whole-number field.
Widget numberField(
  TextEditingController c,
  String label,
  ValueChanged<String> onChanged,
) => TextField(
  controller: c,
  keyboardType: TextInputType.number,
  decoration: InputDecoration(labelText: label),
  onChanged: onChanged,
);

/// The form rows that choose the gates to turn off and the linked subjects.
List<Widget> gateAndSubjectRows(
  BuildContext context,
  FocusStatus status, {
  required Set<String> off,
  required Set<String> linked,
  required VoidCallback changed,
}) {
  final l = AppLocalizations.of(context);
  final text = Theme.of(context).textTheme;
  return [
    Text(l.gatesOff, style: text.titleSmall),
    for (final g in status.gates)
      CheckboxListTile(
        value: off.contains(g.id),
        onChanged: g.replaceable
            ? (v) {
                (v ?? false) ? off.add(g.id) : off.remove(g.id);
                changed();
              }
            : null,
        title: ContentText(g.label),
        subtitle: g.replaceable ? null : Text(l.gateKept),
      ),
    if (status.subjects.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.sm),
      Text(l.subjects, style: text.titleSmall),
      Wrap(
        spacing: AppSpacing.sm,
        children: [
          for (final s in status.subjects)
            FilterChip(
              label: ContentText(s.title),
              selected: linked.contains(s.id),
              onSelected: (v) {
                v ? linked.add(s.id) : linked.remove(s.id);
                changed();
              },
            ),
        ],
      ),
    ],
  ];
}
