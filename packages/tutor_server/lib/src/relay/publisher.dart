/// Writes what the app reads of the lessons: the sessions, the list of them,
/// `live` and `stats`.
///
/// Each write follows one on this disk and may be done twice, so what a crash
/// left out is written at the next [Publisher.startup]. A message is written
/// once; after that only new ones are merged in, so an app that listens loads
/// each just once.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/leetcode_bar.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/relay/shown_bars.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/session_history.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/stats.dart';
import 'package:tutor_server/src/store.dart';

/// The one writer of these nodes, except for `user` of a session.
class Publisher {
  /// Of the lessons of [_engine] to [_tree]. [diagrams] is the folder of the
  /// drawings, and [pictureUrl] finds the small picture of a page of Commons.
  new(
    this._tree,
    this._engine,
    this._done, {
    required this.bar,
    required this.pictureUrl,
    required this.diagrams,
    Duration Function()? elapsed,
  }) : _bars = ShownBars(elapsed);

  final Tree _tree;
  final Engine _engine;
  final DoneMap _done;

  /// Makes the LeetCode bar.
  final LeetcodeBar bar;

  /// Finds a picture.
  final Future<String?> Function(String page) pictureUrl;

  /// Has the drawings.
  final Directory diagrams;

  final ShownBars _bars;
  final _queue = OneByOne();
  final Map<String, int> _messages = {}; // how many the database has
  final Map<String, int> _revs = {};
  Json? _live;
  bool _isLiveKnown = false;
  String _stats = '';
  int _statsRev = 0;

  void Function(String) get _warn => _engine.all.warn;

  String get _liveId => _engine.live?.talk.sessionId ?? '';

  NodeSources _sources() {
    final store = _engine.store;
    final now = _engine.clock.time;
    return NodeSources(
      history: HistoryView(
        fronts: {
          for (final card in _engine.source.cards()) card.id: card.front,
        },
        live: _liveId,
        done: switch (store.progress()['cards_done']) {
          final Json done => done.keys.toSet(),
          _ => const {},
        },
        archived: store.archived().keys.toSet(),
      ),
      now: now,
      deviceOf: _done.deviceOf,
      pictureUrl: pictureUrl,
      diagrams: diagrams,
      warn: _warn,
      bar: (subject, card) => bar.of(subject, card, now),
    );
  }

  /// Session [id] as it is published; null when it does not exist.
  Future<SessionNodes?> nodesOf(String id) =>
      SessionNodes.of(_engine.store, id, _sources());

  /// `live` as it is now; null when no lesson runs.
  Json? liveNode() {
    final live = _engine.live;
    if (live == null) return null;
    final id = live.talk.sessionId;
    return {
      'session': id,
      'subject': _engine.source.subject,
      'card': live.card.id,
      'since': _live?['session'] == id
          ? _live!['since']
          : msOf(_engine.clock.time),
    };
  }

  /// Publishes session [id]; each message again if [isFull].
  Future<void> session(String id, {bool isFull = false}) =>
      _queue.run(() async {
        final nodes = await nodesOf(id);
        if (nodes == null) return;
        final base = 'sessions/$id';
        final bar = nodes.meta['leetcode'] as Json?;
        // The null removes the bar of an earlier phase.
        await _tree.patch('$base/meta', {'leetcode': null, ...nodes.meta});
        _bars
          ..shows(id, bar)
          ..runs(id, isRunning: nodes.meta['stopped'] == false);
        final messages = nodes.messages;
        final had = _messages[id];
        if (isFull || had == null || had > messages.length) {
          await _tree.put('$base/msgs', messages);
        } else if (had < messages.length) {
          await _tree.patch(
            '$base/msgs',
            Map.fromEntries(messages.entries.skip(had)),
          );
        }
        final receipts = nodes.receipts;
        await _tree.put('$base/receipts', receipts.isEmpty ? null : receipts);
        await _tree.put('session_index/$id', nodes.row);
        _messages[id] = messages.length;
        _revs[id] = nodes.rev;
      });

  /// Takes the bar away from each session but the one that runs.
  Future<void> _dropOldBars() => _queue.run(() async {
    for (final id in _bars.besides(_liveId)) {
      await _tree.put('sessions/$id/meta/leetcode', null);
      _bars.shows(id, null);
    }
  });

  /// Asks the guard again, so that a credit shows without a new message.
  Future<void> _refreshBar() async {
    final live = _engine.live;
    if (live == null) return;
    final id = live.talk.sessionId;
    if (!_bars.isDue(id)) return;
    final made = await bar.of(
      _engine.source.subject,
      live.card.id,
      _engine.clock.time,
    );
    await _queue.run(() async {
      if (_bars.isNews(id, made)) {
        await _tree.put('sessions/$id/meta/leetcode', made);
      }
      _bars.shows(id, made);
    });
  }

  /// Publishes `live` if it changed.
  Future<void> live() async {
    final node = liveNode();
    if (_isLiveKnown && jsonEncode(node) == jsonEncode(_live)) return;
    await _tree.put('live', node);
    _live = node;
    _isLiveKnown = true;
  }

  /// Publishes `stats` if it changed, and then counts `rev/stats` up.
  Future<void> stats() async {
    final ledger = bar.credit.ledger;
    final all = _engine.all;
    await spendCarry(ledger, all.clock() / 1000); // first, so that it shows
    final node = statsOf(all, ledger);
    final text = jsonEncode(node);
    if (text == _stats) return;
    await _tree.put('stats', node);
    await _tree.patch('rev', {'stats': ++_statsRev});
    _stats = text;
  }

  /// Publishes all that a request on [sessions] may have changed.
  Future<void> after(Set<String> sessions) async {
    for (final id in sessions.toList()..sort()) {
      if (id.isNotEmpty) await session(id);
    }
    await live();
    await stats();
  }

  /// Publishes what changed in the live session without the relay.
  Future<void> refresh() async {
    await _dropOldBars();
    final id = _liveId;
    if (id.isNotEmpty) {
      if (transcriptRev(_engine.store, id, warn: _warn) != _revs[id]) {
        await session(id);
      } else {
        await _refreshBar();
      }
    }
    await live();
  }

  /// Publishes each session of which the database has an older copy, or all if
  /// [isForced]; gives how many.
  Future<int> startup({bool isForced = false}) async {
    final rows = await _tree.get('session_index');
    final rev = await _tree.get('rev/stats');
    _statsRev = rev is int ? rev : 0;
    final store = _engine.store;
    var count = 0;
    for (final file in transcriptsIn(store.sessions)) {
      final name = file.uri.pathSegments.last;
      final id = name.substring(0, name.length - '.jsonl'.length);
      if (!isSessionId(id)) continue;
      final remote = switch (rows) {
        Map() when rows[id] is Map => (rows[id] as Map)['rev'],
        _ => 0,
      };
      final there = remote is int ? remote : 0;
      if (isForced || there < transcriptRev(store, id, warn: _warn)) {
        await session(id, isFull: true);
        count++;
      } else {
        _revs[id] = there;
      }
    }
    await live();
    await stats();
    return count;
  }
}
