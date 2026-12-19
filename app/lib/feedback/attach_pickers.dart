/// Where a report's attachments come from: any files (multi-select), the
/// phone's camera, and Ctrl+V in the browser. Widget tests pass their own.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/feedback/paste_files.dart';

/// Opens a picker; an empty list when cancelled.
typedef PickAttachments = Future<List<Attachment>> Function();

/// The ways a report can gather files.
class AttachPickers {
  /// Creates the set; [camera] null hides the camera button.
  const new({required this.files, required this.pastes, this.camera});

  /// Any file type, several at once.
  final PickAttachments files;

  /// One photo from the camera (phone only).
  final PickAttachments? camera;

  /// Files pasted with Ctrl+V while the dialog is open.
  final Stream<Attachment> Function() pastes;
}

/// The real pickers of this platform.
// coverage:ignore-start
AttachPickers platformPickers() => AttachPickers(
  files: _pickFiles,
  camera: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? _takePhoto
      : null,
  pastes: pastedFiles,
);

Future<List<Attachment>> _pickFiles() async {
  final picked = await FilePicker.pickFiles();
  return [for (final f in picked) (name: f.name, bytes: await f.readAsBytes())];
}

Future<List<Attachment>> _takePhoto() async {
  final shot = await ImagePicker().pickImage(
    source: ImageSource.camera,
    maxWidth: 2000,
    imageQuality: 85,
  );
  if (shot == null) return const [];
  return [(name: shot.name, bytes: await shot.readAsBytes())];
}
// coverage:ignore-end
