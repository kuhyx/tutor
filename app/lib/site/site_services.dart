/// The app's services over the browser's own database: the real app, with the
/// cloud and the PC replaced by [SiteDb] and [SiteTutor].
library;

import 'dart:convert';

import 'package:crdt_sync/crdt_sync.dart'
    show FirebaseCredentials, InMemoryCredentialStore;
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/history/history.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/presence/client_beacon.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/site/sample_deck.dart';
import 'package:tutor/site/site_db.dart';
import 'package:tutor/site/site_deck.dart';
import 'package:tutor/site/site_worker.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/auth.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/sync/rev_watcher.dart';
import 'package:tutor/util/ulid.dart';

/// Stands in for this browser's device id.
const siteDevice = '00000000-0000-4000-8000-000000000001';

/// Never used to reach anything: the app only asks that it is complete.
const siteConfig = FirebaseConfig(
  apiKey: 'site',
  databaseUrl: 'https://site',
  syncUid: 'site',
  serverClientId: '',
);

/// The tree a first visit starts with: the sample deck.
Json siteSeed(int now) {
  final deck = parseDeck(sampleDeck, name: 'sample', now: now);
  var tree = setAt(null, Paths.meta, {'schema': 1, 'min_client': 1});
  tree = setAt(tree, Paths.rev, {'catalog': 1, 'stats': 1});
  tree = setAt(tree, '${Paths.prefs}/current_subject', deck.id);
  return setAt(tree, '${Paths.subjects}/${deck.id}', deck.node)! as Json;
}

/// The pretend PC's heartbeat, so the app sees it online.
void siteBeat(SiteDb db) {
  final now = DateTime.now().millisecondsSinceEpoch;
  db.write('${Paths.workers}/w', {
    'host': 'browser',
    'pid': 1,
    'version': 'site',
    'started': now,
    'beat': now,
  });
}

/// Everything the site build runs on.
class Site {
  Site._(this.db, this.tutor, this.services);

  /// The database.
  final SiteDb db;

  /// The stand-in worker.
  final SiteTutor tutor;

  /// The app's services.
  final TutorServices services;

  /// Opens the saved database in [kv], or seeds a new one.
  static Future<Site> open(KvStore kv) async {
    final db = await SiteDb.open(
      kv,
      () => siteSeed(DateTime.now().millisecondsSinceEpoch),
    );
    final store = InMemoryCredentialStore();
    await store.save(
      FirebaseCredentials(
        idToken: 'site',
        refreshToken: 'site',
        expiresAt: DateTime.now().add(const Duration(days: 3650)),
      ),
    );
    final client = db.client;
    final stream = db.stream;
    final ulid = UlidGenerator();
    final events = EventLog(
      client: client,
      kv: kv,
      dev: siteDevice,
      ulid: ulid,
    );
    final outbox = PutOutbox(client, kv);
    final tutor = SiteTutor(db, events);
    db.worker = tutor.call;
    siteBeat(db);
    final services = TutorServices(
      config: siteConfig,
      dev: siteDevice,
      kv: kv,
      auth: TutorAuth(config: siteConfig, store: store),
      client: client,
      stream: stream,
      relay: RequestRelay(
        client: client,
        stream: stream,
        dev: siteDevice,
        ulid: ulid,
      ),
      presence: PresenceWatcher(stream),
      beacon: ClientBeacon(client: client, dev: siteDevice, platform: 'web'),
      rev: RevWatcher(stream),
      events: events,
      home: HomeLoader(client: client, kv: kv, events: events, outbox: outbox),
      catalog: Catalog(client: client, kv: kv),
      history: HistoryRepo(client, kv),
      feedback: FeedbackSender(outbox: outbox, dev: siteDevice, ulid: ulid),
      outbox: outbox,
    );
    return Site._(db, tutor, services);
  }

  /// Adds the deck in [text] (a file called [name]) and makes it current.
  /// Throws [FormatException] on a bad file.
  void addDeck(String text, {required String name}) {
    final deck = parseDeck(
      text,
      name: name,
      now: DateTime.now().millisecondsSinceEpoch,
    );
    final catalog = db.read('${Paths.rev}/catalog') as int? ?? 0;
    db
      ..write('${Paths.subjects}/${deck.id}', deck.node)
      ..write('${Paths.prefs}/current_subject', deck.id)
      ..write('${Paths.rev}/catalog', catalog + 1);
  }

  /// Like [addDeck], from a file's bytes.
  void addDeckBytes(List<int> bytes, {required String name}) =>
      addDeck(utf8.decode(bytes), name: name);
}
