/// Takes the reports of the app out of the database and into the
/// [FeedbackLog], with the files that came with them.
library;

import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/feedback_snapshot.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/upload.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

const _mostFiles = 8;
const _mostParts = 16;
const _mostRoute = 500;
const _mostName = 80;
const _idLength = 36;
final _messageKey = RegExp(r'^m(\d{4})$');
final _unsafe = RegExp('[^A-Za-z0-9._-]+');
final _edges = RegExp(r'^[._]+|[._]+$');

/// Moves the reports of one worker.
class FeedbackDrain {
  /// Into [reports].
  const new(this._relay, this.reports);

  final RelayParts _relay;

  /// Where they go.
  final FeedbackLog reports;

  void _warn(String line) => _relay.log('WARNING', line);

  /// Moves every report that waits; gives how many were new.
  Future<int> run() async {
    final waiting = await _relay.tree.get('feedback');
    if (waiting is! Map) return 0;
    final seen = {for (final one in reports.read()) one['fid']};
    var moved = 0;
    for (final id in waiting.keys.cast<String>().toList()..sort()) {
      if (!isUlid(id)) {
        _warn('feedback key ${firstChars(id, 40)} is no ULID; ignored');
        continue;
      }
      if (!seen.contains(id) && await _move(id, waiting[id])) moved++;
      await _relay.tree.delete('feedback/$id');
    }
    return moved;
  }

  Future<bool> _move(String id, Object? node) async {
    try {
      if (node is! Json) throw const FormatException('it is no object');
      final report = _reportOf(id, node);
      final files = await _save(id, node['files']);
      reports.record({...report, if (files.isNotEmpty) 'attachments': files});
      return true;
    } on FormatException catch (error) {
      _warn('feedback $id dropped: ${error.message}');
      return false;
    }
  }

  Conversation? _talkOf(Object? session) {
    final live = _relay.engine.live?.talk;
    if (session is! String || !isSessionId(session)) return null;
    if (session == live?.sessionId) return live;
    final file = _relay.engine.store.transcript(session);
    if (!file.existsSync()) return null;
    return SessionReplay.of(file, warn: _warn)?.conversation;
  }

  Json _reportOf(String id, Json node) {
    final session = node['session'];
    final talk = _talkOf(session);
    final messages = talk?.messages ?? const [];
    final number = switch (node['msg']) {
      final String key => _messageKey.firstMatch(key)?.group(1),
      _ => null,
    };
    final said = checkedFeedback({
      ...node,
      'message_index': number == null ? null : int.parse(number) - 1,
    }, messages.length);
    final device = textOr(node['dev']);
    return {
      'category': said.category,
      'text': said.text,
      'session_id': messages.isEmpty ? null : session,
      'card_id': switch (said.message) {
        final int at => _cardAt(talk!, at),
        null => null,
      },
      'page_url': firstChars(textOr(node['route']), _mostRoute),
      'user_agent':
          'relay device '
          '${device.isEmpty ? '?' : firstChars(device, _idLength)}',
      'fid': id,
      if (said.message case final int at) ...{
        'message_index': at,
        'snapshot': feedbackSnapshot(messages, at),
      },
    };
  }

  /// The card that was on the screen at the message [index].
  static String? _cardAt(Conversation talk, int index) {
    for (final message in talk.messages.take(index + 1).toList().reversed) {
      if (message['role'] != 'card') continue;
      final card = textOr(message['card_id']);
      if (card.isNotEmpty) return card;
    }
    return talk.cards.firstOrNull;
  }

  /// Saves the files of the report [id]; gives their paths. One that fails is
  /// left out.
  Future<List<String>> _save(String id, Object? files) async {
    if (files is! List<Object?>) return [];
    final saved = <String>[];
    for (final (at, file) in files.take(_mostFiles).indexed) {
      final upload = file is Json ? file['upload'] : null;
      if (file is! Json || upload is! String || !isUlid(upload)) {
        _warn('feedback $id: attachment ${at + 1} has no upload id');
        continue;
      }
      try {
        final node = await _relay.tree.get('uploads/$upload');
        final parts = file['chunks'];
        if (parts is! int || parts <= 0 || parts > _mostParts) {
          throw const FormatException('it has a bad number of parts');
        }
        final bytes = uploadedBytes(node, parts: parts, hash: file['sha256']);
        final folder = '${reports.root.path}/feedback_files/$id';
        final path = '$folder/${at + 1}-${_nameOf(file['name'])}';
        File(path)
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes);
        saved.add(path);
      } on RtdbError catch (error) {
        _warn('feedback $id: upload $upload: ${describeError(error)}');
        continue;
      } on FormatException catch (error) {
        _warn('feedback $id: upload $upload: ${error.message}');
      }
      await _dropUpload(upload);
    }
    return saved;
  }

  Future<void> _dropUpload(String upload) async {
    try {
      await _relay.tree.delete('uploads/$upload');
    } on RtdbError catch (error) {
      _warn('upload $upload was not deleted: ${describeError(error)}');
    }
  }

  static String _nameOf(Object? said) {
    final name = (textOr(said).isEmpty ? 'file' : textOr(said))
        .replaceAll(_unsafe, '_')
        .replaceAll(_edges, '');
    return name.isEmpty ? 'file' : firstChars(name, _mostName);
  }
}
