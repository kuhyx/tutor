/// Report a problem (`static/report.js`): for the developer, never sent to
/// the tutor. Only a text box and attachments (kuhy, 2026-12-19: "it should
/// only show the input box, + an ability to copy and paste / attach
/// images/files"). Where the flag was clicked decides the session and
/// message it is about; neither is shown nor chosen. The text and the
/// files are kept when saving fails.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/feedback/attach_pickers.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/model/stats.dart' as stats;
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/icon_field.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The report form.
class ReportDialog extends StatefulWidget {
  /// Creates the form; [pickers] defaults to this platform's.
  const new({
    required this.sender,
    required this.route,
    this.session,
    this.msg,
    this.pickers,
    super.key,
  });

  /// Writes the report.
  final FeedbackSender sender;

  /// Screen it was opened from.
  final String route;

  /// Session it is about.
  final String? session;

  /// Message it is about.
  final String? msg;

  /// Where attachments come from (tests pass fakes).
  final AttachPickers? pickers;

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  final _text = TextEditingController();
  final List<Attachment> _files = [];
  late final AttachPickers _pickers = widget.pickers ?? platformPickers();
  StreamSubscription<Attachment>? _pastes;
  String? _semanticError;
  String? _saved;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _pastes = _pickers.pastes().listen(_add);
  }

  @override
  void dispose() {
    unawaited(_pastes?.cancel());
    _text.dispose();
    super.dispose();
  }

  void _add(Attachment f) {
    if (!mounted || _saved != null) return;
    setState(() => _files.add(f));
  }

  Future<void> _pick(PickAttachments pick) async {
    try {
      (await pick()).forEach(_add);
    } on Object catch (error) {
      // `on Object`: a platform picker can throw anything; shown, not lost.
      if (mounted) setState(() => _semanticError = 'Not attached: $error');
    }
  }

  /// A picture pasted from the phone keyboard (Gboard's image insert).
  void _inserted(KeyboardInsertedContent c) {
    final bytes = c.data;
    if (bytes == null || bytes.isEmpty) return;
    final ext = c.mimeType.split('/').last;
    _add((name: 'pasted.$ext', bytes: bytes));
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _semanticError = null;
    });
    try {
      final fid = await widget.sender.send(
        text: _text.text,
        route: widget.route,
        session: widget.session,
        msg: widget.msg,
        files: List.of(_files),
      );
      setState(() => _saved = fid);
    } on Object catch (error) {
      // `on Object`: an empty text is an ArgumentError; both are shown and
      // the report stays in the box.
      setState(
        () => _semanticError = 'Not saved: $error. Your report is kept.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_saved != null) {
      return AlertDialog(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CueChip(kind: CueKind.ok, semanticLabel: 'Report saved'),
            const SizedBox(width: AppSpacing.md),
            IdChip(_saved!),
          ],
        ),
        actions: [
          GlyphButton(
            icon: Icons.check,
            semanticLabel: 'Close',
            filled: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      );
    }
    final camera = _pickers.camera;
    return AlertDialog(
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldLabel(
              semanticLabel: 'What is wrong?',
              child: TextField(
                controller: _text,
                autofocus: true,
                maxLength: stats.Feedback.maxText,
                maxLines: 5,
                minLines: 3,
                decoration: iconDecoration(Icons.edit_note),
                contentInsertionConfiguration: ContentInsertionConfiguration(
                  onContentInserted: _inserted,
                ),
              ),
            ),
            if (_files.isNotEmpty)
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final (i, f) in _files.indexed)
                    _AttachmentTile(
                      key: ValueKey('attachment-$i'),
                      file: f,
                      onRemove: () => setState(() => _files.removeAt(i)),
                    ),
                ],
              ),
            if (_semanticError != null)
              CueChip(
                key: ValueKey(_semanticError),
                kind: CueKind.error,
                semanticLabel: _semanticError!,
              ),
          ],
        ),
      ),
      actions: [
        GlyphButton(
          icon: Icons.attach_file,
          semanticLabel: 'Attach files',
          onPressed: _files.length >= maxAttachments
              ? null
              : () => unawaited(_pick(_pickers.files)),
        ),
        if (camera != null)
          GlyphButton(
            icon: Icons.photo_camera_outlined,
            semanticLabel: 'Take a photo',
            onPressed: _files.length >= maxAttachments
                ? null
                : () => unawaited(_pick(camera)),
          ),
        GlyphButton(
          icon: Icons.close,
          semanticLabel: 'Cancel',
          onPressed: () => Navigator.pop(context),
        ),
        GlyphButton(
          icon: Icons.save_outlined,
          semanticLabel: 'Save report',
          tooltip: (l) => l.tooltip_save,
          filled: true,
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}

/// One attachment: a thumbnail for a picture, else a file glyph and its
/// name; the cross removes it before Save.
class _AttachmentTile extends StatelessWidget {
  const new({required this.file, required this.onRemove, super.key});

  final Attachment file;
  final VoidCallback onRemove;

  static const double _side = 72;

  @override
  Widget build(BuildContext context) {
    final picture = mimeOf(file.name).startsWith('image/');
    return SizedBox(
      width: _side,
      child: Stack(
        children: [
          Column(
            children: [
              SizedBox.square(
                dimension: _side,
                child: picture
                    ? Image.memory(
                        file.bytes,
                        fit: BoxFit.cover,
                        semanticLabel: 'Attached picture',
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined),
                      )
                    : const Icon(
                        Icons.insert_drive_file_outlined,
                        size: 40,
                        semanticLabel: 'Attached file',
                      ),
              ),
              if (!picture)
                ContentText(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          Positioned(
            top: 0,
            right: 0,
            child: GlyphButton(
              icon: Icons.cancel,
              semanticLabel: 'Remove attachment',
              onPressed: onRemove,
            ),
          ),
        ],
      ),
    );
  }
}
