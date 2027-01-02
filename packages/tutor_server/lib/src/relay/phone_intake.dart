/// Takes in what a phone taught while this PC was away.
///
/// The changed subjects come first (`phone/{device}/subjects/{subject}/{id}`),
/// so that the sessions find their cards; each gets the answer `taken/{id}`.
/// This PC also publishes `phone/profile`, which the phone teaches with while
/// this is off.
///
/// The phone writes `phone/{device}/sessions/{session}/l00001` and on, one line
/// of the transcript each. This side checks and adds them, pays their minutes
/// by its own clock, and then answers `phone/{device}/taken/{session}` with how
/// many it has: the phone may delete those. A pay that is held or failed is
/// tried again in each round, without the phone.
library;

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/phone_hash.dart';
import 'package:tutor_server/src/phone_subjects.dart';
import 'package:tutor_server/src/phone_take.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/store.dart';

const _root = 'phone';
final _setId = RegExp(r'^[0-9A-Za-z_-]{1,64}$');
final _line = RegExp(r'^l(\d{5})$');

Json _mapOr(Object? value) => value is Json ? value : {};

Iterable<String> _sorted(Json node, bool Function(String) isGood) =>
    node.keys.where(isGood).toList()..sort();

/// The PC's side of `phone/`; it does nothing while that is empty.
class PhoneIntake {
  /// For the lessons of [_relay]; what does not fit is told in [reports].
  new(this._relay, FeedbackLog reports)
    : _lines = PhoneTake(
        _relay.engine.store,
        reports,
        warn: _relay.engine.all.warn,
      ),
      _changes = PhoneSubjects(_relay.engine.all.subjects, reports);

  final RelayParts _relay;
  final PhoneTake _lines;
  final PhoneSubjects _changes;
  final _rounds = OneByOne();

  void _warn(String line) => _relay.log('WARNING', line);

  /// One round: the subjects of each phone, its sessions, then what is due.
  Future<void> sync() => _rounds.run(() async {
    final tree = await _read();
    for (final device in _sorted(tree, isDeviceId)) {
      final node = _mapOr(tree[device]);
      await _takeSubjects(device, node);
      await _takeSessions(device, node);
    }
    await _payDue();
    await _publishProfiles(_mapOr(tree['profile']));
  });

  /// Takes in first, as the phone may just have handed [session] over.
  ///
  /// Also for a session that is already here: its last lines would go aside
  /// later, behind the turns of the PC. A failure leaves what is on the disk.
  Future<void> beforeResume(String session) async {
    final isKnown = _relay.engine.store.transcript(session).existsSync();
    if (isKnown && !_lines.index.read().containsKey(session)) return;
    try {
      await sync();
    } on Object catch (error) {
      _warn(
        'the phone take-in before $session failed: ${describeError(error)}',
      );
    }
  }

  Future<Json> _read() async {
    final client = _relay.tree.client;
    final sealer = client.sealer;
    if (sealer == null) return {}; // locked: nothing can be trusted yet
    final raw = await client.raw().get('${client.layout.root}/$_root');
    return _mapOr(await _opened(sealer, [_root], raw));
  }

  /// [node] with its sealed units opened, and without what is not sealed.
  ///
  /// The client of the tree gives that too, and anyone who can write to the
  /// database may have made it without the password.
  Future<Object?> _opened(
    RelaySealer sealer,
    List<String> parts,
    Object? node,
  ) async {
    if (node == null) return null;
    final kind = sealer.layout.classify(parts).kind;
    final path = parts.join('/');
    if (node is Map) {
      if (kind == E2eRuleKind.struct) {
        return <String, Object?>{
          for (final MapEntry(:key, :value) in node.entries)
            '$key': ?await _opened(sealer, [...parts, '$key'], value),
        };
      }
      if (kind == E2eRuleKind.unit && node[kSealedKey] is String) {
        // Only the sealed part: a field beside it would replace what it holds.
        return await sealer.open(path, {kSealedKey: node[kSealedKey]});
      }
    }
    _warn('the phone node $path is not sealed, dropped');
    return null;
  }

  Future<void> _takeSubjects(String device, Json node) async {
    final taken = _mapOr(node['taken']);
    final subjects = _mapOr(node['subjects']);
    for (final subject in _sorted(subjects, isSlug)) {
      final sets = _mapOr(subjects[subject]);
      for (final id in _sorted(sets, _setId.hasMatch)) {
        if (taken.containsKey(id)) continue;
        final answer = _changes.take(
          subject,
          device,
          id,
          sets[id],
          (_relay.now() * 1000).truncate(),
        );
        await _relay.tree.put('$_root/$device/taken/$id', answer);
      }
    }
  }

  Future<void> _takeSessions(String device, Json node) async {
    final taken = _mapOr(node['taken']);
    final sessions = _mapOr(node['sessions']);
    for (final session in _sorted(sessions, isSessionId)) {
      final lines = {
        for (final MapEntry(:key, :value) in _mapOr(sessions[session]).entries)
          if (_line.firstMatch(key) case final found?)
            int.parse(found.group(1)!): value,
      };
      final many = _lines.take(session, device, lines, _relay.now());
      final told = switch (_mapOr(taken[session])['n']) {
        final int told => told,
        _ => 0,
      };
      if (many <= told) continue;
      await _settle(session, device);
      await _relay.tree.put('$_root/$device/taken/$session', {
        'n': many,
        'refused': _lines.refused(session, device),
      });
    }
  }

  Future<void> _payDue() async {
    final index = _lines.index.read();
    for (final session in _sorted(index, (_) => true)) {
      if (index[session] case {'dev': final String device, 'due': true}) {
        await _settle(session, device);
      }
    }
  }

  Future<void> _settle(String session, String device) =>
      _lines.settle(session, device, _relay.now(), _relay.engine.pay.payPhone);

  Future<void> _publishProfiles(Json published) async {
    final store = _relay.engine.all.subjects;
    final profiles = {
      for (final subject in store.subjects()) subject: ?store.profile(subject),
    };
    final hash = baseHash(profiles);
    if (hash == published['sha'] || (profiles.isEmpty && published.isEmpty)) {
      return;
    }
    await _relay.tree.put('$_root/profile', {
      'v': 1,
      'sha': hash,
      'profile': profiles,
    });
  }
}
