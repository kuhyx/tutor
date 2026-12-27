import 'package:crdt_sync/crdt_sync.dart' show InMemoryCredentialStore;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/phone/phone_relay.dart';
import 'package:tutor/phone/phone_stream.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/storage/kv_store.dart';

void main() {
  test('open wires every service around one device id', () async {
    final kv = MemoryKv();
    final s = await TutorServices.open(
      const FirebaseConfig(
        apiKey: 'k',
        databaseUrl: 'https://db',
        syncUid: 'u',
        serverClientId: '',
      ),
      store: InMemoryCredentialStore(),
      kv: kv,
      httpClient: MockClient((_) async => http.Response('null', 200)),
    );
    expect(isDeviceId(s.dev), isTrue);
    expect(s.relay.dev, s.dev);
    expect(s.events.dev, s.dev);
    expect(s.kv, same(kv));
    expect(await s.auth.hasSession(), isFalse);
    expect(s.presence.state.value.name, 'checking');
    expect(s.home.events, same(s.events));
    expect(s.config.syncUid, 'u');
    expect(s.client, same(s.relay.client));
    // Tests run as Android: the relay keeps the PC's own listens.
    expect((s.stream as PhoneStream).pc, same(s.relay.stream));
  });

  test('the desktop page and other platforms have no phone mode', () async {
    Future<TutorServices> open({Uri? wrapper}) => TutorServices.open(
      const FirebaseConfig(
        apiKey: 'k',
        databaseUrl: 'https://db',
        syncUid: 'u',
        serverClientId: '',
      ),
      store: InMemoryCredentialStore(),
      kv: MemoryKv(),
      wrapperBase: wrapper,
      httpClient: MockClient((_) async => http.Response('null', 200)),
    );
    final android = await open();
    expect(android.phone, isNotNull);
    expect(android.relay, isA<PhoneRelay>());
    expect(android.stream, isA<PhoneStream>());
    final page = await open(wrapper: Uri.parse('http://127.0.0.1:8778'));
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final s in [page, await open()]) {
      expect(s.phone, isNull);
      expect(s.relay.runtimeType, RequestRelay);
      expect(s.stream, isNot(isA<PhoneStream>()));
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('default stores: shared_preferences and the keystore', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await TutorServices.open(
      const FirebaseConfig(
        apiKey: 'k',
        databaseUrl: 'https://db',
        syncUid: 'u',
        serverClientId: '',
      ),
      httpClient: MockClient((_) async => http.Response('null', 200)),
    );
    expect(s.kv, isA<PrefsKv>());
    // No platform channel in tests: the keystore read fails, which reads
    // as "signed out" rather than crashing.
    expect(await s.auth.hasSession(), isFalse);
  });

  test('a default HTTP client when none is injected', () async {
    final s = await TutorServices.open(
      const FirebaseConfig(
        apiKey: 'k',
        databaseUrl: 'https://db',
        syncUid: 'u',
        serverClientId: '',
      ),
      store: InMemoryCredentialStore(),
      kv: MemoryKv(),
    );
    expect(s.client.httpClient, isA<http.Client>());
  });
}
