/// The io half of `paste_files.dart`: the phone attaches by picker or
/// camera; its keyboard pastes only text into the box.
library;

import 'package:tutor/feedback/feedback_sender.dart';

/// No pasted files off the web.
Stream<Attachment> pastedFiles() => const Stream.empty();
