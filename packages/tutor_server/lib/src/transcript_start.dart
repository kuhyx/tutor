/// What a transcript says of itself at its start: the card, the subject.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

/// The first line of [file]; the rest can be long.
String firstLineOf(File file) {
  final open = file.openSync();
  try {
    final bytes = <int>[];
    while (true) {
      final part = open.readSync(4096);
      final end = part.indexOf(10);
      bytes.addAll(end < 0 ? part : part.sublist(0, end));
      if (end >= 0 || part.isEmpty) return utf8.decode(bytes);
    }
  } finally {
    open.closeSync();
  }
}

/// The `start` of the transcript [file]; empty when it has none.
Json transcriptStart(File file, {required void Function(String) warn}) {
  Json? startIn(String text) => eventsIn(
    text,
    file.path,
    warn: warn,
  ).where((event) => event['type'] == 'start').firstOrNull;
  // It is nearly always the first line, and a transcript can be long.
  return startIn(firstLineOf(file)) ?? startIn(file.readAsStringSync()) ?? {};
}

/// The subject of the transcript [file]; null before there were any.
String? transcriptSubject(File file, {required void Function(String) warn}) =>
    switch (transcriptStart(file, warn: warn)['subject']) {
      final String subject => subject,
      _ => null,
    };
