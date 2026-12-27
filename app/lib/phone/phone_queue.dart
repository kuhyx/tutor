/// Which side has each request: never both. A request on its way to the phone
/// is kept on the device, so a killed app can send the same rid again.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/phone/phone_send.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/rtdb_client.dart';

/// The requests of one app run, and the kept ones.
class PhoneQueue {
  /// [atPhone] is the relay's set of rids given to the phone.
  new(this.client, this.kv, this.atPhone);

  /// The key of the kept requests.
  static const key = 'phone.moving';

  /// How many are kept.
  static const cap = 20;

  /// The PC's database.
  final RtdbClient client;

  /// The device's own values.
  final KvStore kv;

  /// Rids given to the phone.
  final Set<String> atPhone;

  // Rids whose PUT may have reached Firebase, and rids whose removal was
  // tried (its answer may have been lost).
  final Set<String> _atPc = {};
  final Set<String> _removing = {};
  // One PUT or withdraw at a time for each rid.
  final Map<String, Future<void>> _locks = {};
  Map<String, Json>? _kept;

  Future<T> _locked<T>(String rid, Future<T> Function() run) async {
    final before = _locks[rid];
    final done = Completer<void>();
    _locks[rid] = done.future;
    try {
      if (before != null) await before;
      return await run();
    } finally {
      done.complete();
      if (identical(_locks[rid], done.future)) unawaited(_locks.remove(rid));
    }
  }

  /// PUTs [pending] for the PC; false when the phone has it already.
  Future<bool> put(PendingRequest pending, SendWatch? sends) {
    final rid = pending.rid;
    return _locked(rid, () async {
      // A run before this one gave it to the phone: never PUT again.
      if (atPhone.contains(rid)) return false;
      try {
        await client.put(Paths.requestReq(rid), pending.req.toJson());
      } on Object catch (error) {
        if (!neverLeft(error) || (sends?.maybeSent(rid) ?? false)) {
          _atPc.add(rid);
        }
        rethrow;
      }
      _atPc.add(rid);
      return true;
    });
  }

  /// Gives [pending] to the phone, taking it from the queue when it may be
  /// there.
  Future<bool> take(PendingRequest pending) {
    final rid = pending.rid;
    return _locked(rid, () async {
      if (atPhone.contains(rid)) return true;
      if (_atPc.contains(rid)) {
        // Kept before the removal: it must not be only in memory in between.
        await keep(pending, onPhone: false);
        if (!await _withdraw(rid)) {
          await drop(rid);
          return false;
        }
        _atPc.remove(rid);
      }
      await keep(pending);
      atPhone.add(rid);
      return true;
    });
  }

  /// Gives [pending] to the phone only when the PC cannot have it.
  Future<bool> takeUnsent(PendingRequest pending) {
    final rid = pending.rid;
    return _locked(rid, () async {
      if (_atPc.contains(rid)) return false;
      await keep(pending);
      atPhone.add(rid);
      return true;
    });
  }

  // Removes the queued request unless the PC has it. Anything short of a
  // removal that is seen to have worked is false.
  Future<bool> _withdraw(String rid) async {
    try {
      final at = await client.getTagged(Paths.request(rid));
      final node = at.value;
      // Gone after our own removal: the answer to it was lost.
      if (node == null) return _removing.contains(rid);
      if (node is! Json || node['claim'] != null || node['result'] != null) {
        return false;
      }
      _removing.add(rid);
      if ((await client.deleteIfMatch(Paths.request(rid), at.etag)).ok) {
        return true;
      }
    } on Object catch (error) {
      // `on Object`: unknown; read again below.
      debugPrint('phone: cannot withdraw $rid (${error.runtimeType})');
    }
    if (!_removing.contains(rid)) return false;
    try {
      return (await client.getTagged(Paths.request(rid))).value == null;
    } on Object catch (error) {
      debugPrint('phone: cannot read $rid (${error.runtimeType})');
      return false;
    }
  }

  Future<Map<String, Json>> _load() async {
    final known = _kept;
    if (known != null) return known;
    final read = <String, Json>{};
    final text = await kv.get(key);
    if (text != null) {
      try {
        final j = jsonDecode(text);
        if (j is Json) {
          for (final MapEntry(key: rid, :value) in j.entries) {
            if (value is Json) read[rid] = value;
          }
        }
      } on FormatException catch (error) {
        debugPrint('phone: the kept requests are unreadable ($error)');
      }
    }
    return _kept ??= read;
  }

  Future<void> _save(Map<String, Json> kept) =>
      kept.isEmpty ? kv.remove(key) : kv.set(key, jsonEncode(kept));

  /// Keeps [pending]; [onPhone]: the PC's queue no longer has it.
  Future<void> keep(PendingRequest pending, {bool onPhone = true}) async {
    final kept = await _load();
    kept[pending.rid] = {'p': onPhone, 'req': pending.req.toJson()};
    while (kept.length > cap) {
      kept.remove(kept.keys.first);
    }
    await _save(kept);
  }

  /// Forgets [rid].
  Future<void> drop(String rid) async {
    final kept = await _load();
    if (kept.remove(rid) != null) await _save(kept);
  }

  /// Forgets [rid] once [status] is its result.
  Future<void> settle(String rid, RelayStatus status) async {
    if (status is RelayDone || status is RelayFailed) await drop(rid);
  }

  /// What the last app run left without a result. Those on the phone are
  /// marked so: they never go to the PC again.
  Future<List<PendingRequest>> kept() async {
    final out = <PendingRequest>[];
    for (final MapEntry(key: rid, :value) in (await _load()).entries) {
      final req = value['req'];
      if (req is! Json) continue;
      try {
        final created = req['created'];
        out.add(
          PendingRequest(
            rid,
            RequestReq.fromJson({
              ...req,
              'created': created is int ? created : null,
            }),
          ),
        );
        if (value['p'] == true) atPhone.add(rid);
      } on FormatException catch (error) {
        debugPrint('phone: a kept request is unreadable ($error)');
      }
    }
    return out;
  }
}
