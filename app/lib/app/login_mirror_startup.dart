// Copyright 2025 The Tutor Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// Restores the sync login from `/sdcard/kuhy-sync/login.json` at startup.
///
/// The Keystore dies with an uninstall, taking the Firebase session and the
/// E2E passphrase with it. crdt_sync_flutter mirrors both to a file on shared
/// storage; reading it back needs "All files access" on Android 11+, which no
/// fresh install has. So the first launch that finds the mirror unavailable
/// sends the user to that Settings page, once, and retries when they return.
library;

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show LoginMirror, LoginMirrorResult, syncLoginMirror;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

/// SharedPreferences flag: the all-files-access prompt was already shown.
///
/// Set before the prompt opens, so a user who declines is not nagged on every
/// launch. The grant stays reachable from Settings → All files access.
const _kAskedKey = 'sync_login_mirror_asked';

/// The build's sync namespace (`--dart-define=SYNC_NAMESPACE=...`). Empty in
/// the release build; a phone test slot sets it so its mirror never shares the
/// prod file.
const _kSyncNamespace = String.fromEnvironment('SYNC_NAMESPACE');

/// The mirror directory for a non-empty [namespace]: a folder of its own so a
/// test build never touches the real login (`/` becomes `-`, one level only).
String _mirrorDirectoryFor(String namespace) =>
    '/sdcard/kuhy-sync-${namespace.replaceAll('/', '-')}';

/// Points the global `LoginMirror.directory` at the namespace's folder.
///
/// An empty namespace (the release build) keeps the package default,
/// `/sdcard/kuhy-sync`. Call before any `syncLoginMirror()` call.
void _applyMirrorNamespace(String namespace) {
  if (namespace.isEmpty) return;
  LoginMirror.directory = _mirrorDirectoryFor(namespace);
}

/// Restores the sync login from external storage if available.
///
/// On Android, first asks once for all-files access when it is not granted:
/// without it `syncLoginMirror()` does not report `unavailable` (a hidden
/// file just reads as empty and gives `synced`), so the grant, not the mirror's
/// verdict, decides whether to ask. The mirror runs after the user returns.
///
/// Returns the [LoginMirrorResult] so callers can log/diagnose. Never throws.
///
/// [mirror] allows tests to inject a fake. [hasAllFilesAccess],
/// [alreadyAsked], [markAsked], [requestAllFilesAccess], [isAndroid], [isWeb]
/// and [namespace] allow testing the control flow without platform channels.
Future<LoginMirrorResult> restoreSyncLogin({
  Future<LoginMirrorResult> Function()? mirror,
  Future<bool> Function()? hasAllFilesAccess,
  Future<bool> Function()? alreadyAsked,
  Future<void> Function()? markAsked,
  Future<bool> Function()? requestAllFilesAccess,
  bool? isAndroid,
  bool? isWeb,
  String namespace = _kSyncNamespace,
}) async {
  // The package's default directory reads dart:io's Platform, which throws in
  // a browser. Setting it first means the initializer never runs there.
  if (isWeb ?? kIsWeb) {
    LoginMirror.directory = null;
    return LoginMirrorResult.disabled;
  }
  try {
    _applyMirrorNamespace(namespace);
    final android =
        isAndroid ?? (defaultTargetPlatform == TargetPlatform.android);
    if (android &&
        !await (hasAllFilesAccess ?? _hasAllFilesAccess)() &&
        !await (alreadyAsked ?? _alreadyAsked)()) {
      // Marked before the prompt opens, so a refusal is not nagged again.
      await (markAsked ?? _markAsked)();
      await (requestAllFilesAccess ?? _requestAllFilesAccess)();
    }
    return await (mirror ?? syncLoginMirror)();
  } on Object {
    return LoginMirrorResult.unavailable;
  }
}

// coverage:ignore-start
Future<bool> _hasAllFilesAccess() => Permission.manageExternalStorage.isGranted;

Future<bool> _alreadyAsked() async =>
    (await SharedPreferences.getInstance()).getBool(_kAskedKey) ?? false;

Future<void> _markAsked() async {
  await (await SharedPreferences.getInstance()).setBool(_kAskedKey, true);
}

Future<bool> _requestAllFilesAccess() async =>
    (await Permission.manageExternalStorage.request()).isGranted;
// coverage:ignore-end
