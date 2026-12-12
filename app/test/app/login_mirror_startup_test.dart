// Copyright 2025 The Tutor Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show LoginMirror, LoginMirrorResult;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/app/login_mirror_startup.dart';

void main() {
  group('restoreSyncLogin', () {
    Future<LoginMirrorResult> run({
      LoginMirrorResult result = LoginMirrorResult.synced,
      bool access = false,
      bool asked = false,
      bool? android = true,
      List<String>? calls,
    }) {
      return restoreSyncLogin(
        mirror: () async {
          calls?.add('mirror');
          return result;
        },
        hasAllFilesAccess: () async => access,
        alreadyAsked: () async => asked,
        markAsked: () async => calls?.add('mark'),
        requestAllFilesAccess: () async {
          calls?.add('request');
          return true;
        },
        isAndroid: android,
      );
    }

    test(
      'asks first when access is missing, even if the mirror says synced',
      () async {
        final calls = <String>[];
        final result = await run(calls: calls);
        expect(result, LoginMirrorResult.synced);
        expect(calls, ['mark', 'request', 'mirror']);
      },
    );

    test('does not ask when access is granted', () async {
      final calls = <String>[];
      await run(access: true, calls: calls);
      expect(calls, ['mirror']);
    });

    test('never asks a second time', () async {
      final calls = <String>[];
      await run(asked: true, calls: calls);
      expect(calls, ['mirror']);
    });

    test('never asks off Android', () async {
      final calls = <String>[];
      await run(android: false, calls: calls);
      expect(calls, ['mirror']);
    });

    test('the default platform decides when unset (Android)', () async {
      final calls = <String>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await run(android: null, calls: calls);
        expect(calls, ['mark', 'request', 'mirror']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('the default platform decides when unset (iOS)', () async {
      final calls = <String>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await run(android: null, calls: calls);
        expect(calls, ['mirror']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('is off in a browser, where dart:io Platform throws', () async {
      final calls = <String>[];
      final result = await restoreSyncLogin(
        mirror: () async {
          calls.add('mirror');
          return LoginMirrorResult.synced;
        },
        isWeb: true,
      );
      expect(result, LoginMirrorResult.disabled);
      expect(calls, isEmpty);
    });

    test('a failure never stops the app starting', () async {
      final result = await restoreSyncLogin(
        mirror: () async => throw StateError('boom'),
      );
      expect(result, LoginMirrorResult.unavailable);
    });
  });

  group('mirror directory by namespace', () {
    Future<String?> dirFor(String namespace) async {
      await restoreSyncLogin(
        mirror: () async => LoginMirrorResult.synced,
        hasAllFilesAccess: () async => true,
        isAndroid: true,
        isWeb: false,
        namespace: namespace,
      );
      return LoginMirror.directory;
    }

    test('empty namespace keeps the default folder, mirror stays on', () async {
      LoginMirror.directory = '/sdcard/kuhy-sync';
      expect(await dirFor(''), '/sdcard/kuhy-sync');
    });

    test('a slash in the namespace becomes a dash', () async {
      expect(await dirFor('sandbox/slot6'), '/sdcard/kuhy-sync-sandbox-slot6');
    });
  });
}
