/// The text of one box, kept in the per-install store while it is unsent:
/// an answer written over several days survives leaving the page or the app.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tutor/sql/lesson_models.dart';
import 'package:tutor/storage/kv_store.dart';

/// Keeps what [box] holds under the key of the open task.
class KeptText {
  /// Starts to watch [box]; nothing is kept before [open].
  new(this._kv, this.box) {
    box.addListener(_save);
  }

  final KvStore _kv;

  /// The box. The owner disposes it, after [close].
  final TextEditingController box;

  String? _opening;
  String? _key;
  String _base = '';
  String _last = '';
  bool _sending = false;

  /// Puts [base] (what the server holds) in the box, or the unsent text kept
  /// under [key] unless [isSent] knows it. What was typed while the page
  /// loaded stays, below the kept text.
  Future<void> open(
    String key, {
    String base = '',
    bool Function(String kept)? isSent,
  }) async {
    _detach();
    _opening = key;
    _base = _last = base;
    if (box.text.isEmpty) _show(base);
    final kept = await _kv.get(key);
    if (_opening != key) return;
    _key = key;
    if (kept != null) {
      final typed = box.text;
      if (isSent != null && isSent(kept)) {
        await _kv.remove(key);
      } else {
        _show(typed == base ? kept : '$kept\n\n$typed');
      }
    }
    _save();
  }

  /// The task is left: the box empties, its text stays kept.
  void leave() {
    _detach();
    box.clear();
  }

  /// Empties the box for a sent answer, which stays kept until [settle]: a
  /// turn that fails must not lose it.
  void send() {
    _sending = true;
    box.clear();
  }

  /// The server has [base] now: only text that differs from it is kept.
  void settle([String base = '']) {
    _sending = false;
    _base = base;
    _save(force: true);
  }

  /// Stops watching the box.
  void close() {
    _detach();
    box.removeListener(_save);
  }

  void _detach() {
    _opening = _key = null;
    _sending = false;
  }

  void _show(String text) => box.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  void _save({bool force = false}) {
    final key = _key;
    final text = box.text;
    if (key == null || (_sending && text.isEmpty)) return;
    if (!force && text == _last) return; // only the cursor moved
    _last = text;
    unawaited(text == _base ? _kv.remove(key) : _kv.set(key, text));
  }
}

/// Whether [thread] already holds [kept] as an answer of kuhy's, alone or
/// with the attachment line the server adds below it.
bool sentIn(List<Bubble> thread, String kept) {
  final text = kept.trim();
  return thread.any(
    (b) => b.mine && (b.md == text || (b.md ?? '').startsWith('$text\n\n`')),
  );
}
