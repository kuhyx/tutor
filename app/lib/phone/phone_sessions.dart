/// What the app knows of each session it saw: its subject and card (for a new
/// session on the same card on the other side) and whose it is.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/storage/kv_store.dart';

/// A session as remembered.
@immutable
class SeenSession {
  /// Creates it.
  const new({
    this.subject,
    this.card,
    this.onPhone = false,
    this.back = false,
    this.free = false,
  });

  /// Its subject.
  final String? subject;

  /// Its card on screen.
  final String? card;

  /// Whether the phone's server runs it.
  final bool onPhone;

  /// Whether the phone handed it over and the PC has not taken it up yet.
  final bool back;

  /// Whether it is a free model chat (the PC only).
  final bool free;
}

/// The kept list, newest last.
class PhoneSessions {
  /// Kept in [kv].
  new(this.kv);

  /// The key.
  static const key = 'phone.sessions';

  /// How many are kept.
  static const cap = 50;

  /// The device's own values.
  final KvStore kv;

  /// Counts up when a session changes sides.
  final ValueNotifier<int> moves = ValueNotifier(0);

  final Map<String, SeenSession> _seen = {};
  Future<void>? _loaded;

  /// Reads the kept list, once.
  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    final text = await kv.get(key);
    if (text == null) return;
    try {
      final j = jsonDecode(text);
      if (j is! Json) return;
      for (final MapEntry(key: sid, :value) in j.entries) {
        if (value is! Json) continue;
        final s = value['s'];
        final c = value['c'];
        _seen.putIfAbsent(
          sid,
          () => SeenSession(
            subject: s is String ? s : null,
            card: c is String ? c : null,
            onPhone: value['p'] == true,
            back: value['b'] == true,
            free: value['f'] == true,
          ),
        );
      }
    } on FormatException catch (error) {
      debugPrint('phone: the kept sessions are unreadable ($error)');
    }
  }

  /// What is known of [sid].
  SeenSession? of(String sid) => _seen[sid];

  /// Whether [sid] is the phone's.
  bool onPhone(String sid) => _seen[sid]?.onPhone ?? false;

  /// Whether the PC has to take [sid] up before anything else.
  bool fromPhone(String sid) => onPhone(sid) || (_seen[sid]?.back ?? false);

  /// Adds what was learned about [sid]; a null leaves the old value.
  void note(
    String sid, {
    String? subject,
    String? card,
    bool? onPhone,
    bool? free,
    bool? back,
  }) {
    final old = _seen[sid];
    final next = SeenSession(
      subject: subject ?? old?.subject,
      card: card ?? old?.card,
      onPhone: onPhone ?? old?.onPhone ?? false,
      // Said where it runs: it is taken up.
      back: back ?? (onPhone == null && (old?.back ?? false)),
      free: free ?? old?.free ?? false,
    );
    if (old != null &&
        old.subject == next.subject &&
        old.card == next.card &&
        old.onPhone == next.onPhone &&
        old.back == next.back &&
        old.free == next.free) {
      return;
    }
    _seen
      ..remove(sid)
      ..[sid] = next;
    while (_seen.length > cap) {
      _seen.remove(_seen.keys.first);
    }
    if ((old?.onPhone ?? false) != next.onPhone) moves.value++;
    unawaited(_save());
  }

  /// The PC has all the phone's work: every session is the PC's again.
  Future<void> takenBack() async {
    await load();
    final theirs = [
      for (final MapEntry(:key, :value) in _seen.entries)
        if (value.onPhone) key,
    ];
    for (final sid in theirs) {
      note(sid, onPhone: false, back: true);
    }
  }

  Future<void> _save() async {
    await load();
    await kv.set(
      key,
      jsonEncode({
        for (final MapEntry(key: sid, value: s) in _seen.entries)
          sid: {
            's': s.subject,
            'c': s.card,
            'p': s.onPhone,
            if (s.back) 'b': true,
            if (s.free) 'f': true,
          },
      }),
    );
  }
}
