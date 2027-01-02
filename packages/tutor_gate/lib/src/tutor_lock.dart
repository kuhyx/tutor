/// What the lock knows, and what its buttons do. All monitors share it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:tutor_gate/src/browser.dart';
import 'package:tutor_gate/src/tutor_hold.dart';
import 'package:tutor_server/gate_window.dart';

/// Reads the progress of today; null when it cannot be read.
typedef ReadProgress = GateProgress? Function();

/// The lock of the tutor, over a [window].
class TutorLock extends ChangeNotifier {
  /// Nothing has been read before [check].
  new({
    required this.window,
    required this.read,
    required this.hold,
    required this.browser,
    required this.strip,
    required this.isDay,
    required this.isProduction,
  });

  /// The window.
  final GateWindow window;

  /// Reads the ledger.
  final ReadProgress read;

  /// Keeps the tutor on the screen.
  final TutorHold hold;

  /// Opens the tutor where nothing can hold it.
  final Browser browser;

  /// Draws the strip that stays while the tutor is open.
  final StripContent Function(TutorLock lock) strip;

  /// Whether only the credit ends it: it must be no way past the lock of cs2.
  final bool isDay;

  /// Whether it takes the keys and the consoles. A demo does not take the
  /// screen for the tutor either.
  final bool isProduction;

  /// The minutes of today; null when they cannot be read.
  GateProgress? get progress => _progress;
  GateProgress? _progress;

  /// What the program ends with.
  int get exitCode => _exitCode;
  int _exitCode = EveningExit.ok;

  bool _isOpening = false;
  bool _isAway = false;

  /// Reads the minutes of today; whether they are paid. What cannot be read
  /// gets a mark, and the lock stays.
  bool check() {
    final now = _progress = read();
    if (now == null) {
      window.fail();
    } else {
      window.clearFailure();
    }
    notifyListeners();
    return now != null && now.paid;
  }

  /// Stands the lock down and opens the tutor, in this order: the page gets no
  /// key while the lock has them. Where nothing can open it the lock stays, or
  /// comes back.
  Future<void> openTutor() async {
    if (_isOpening || _isAway || window.closing) return;
    _isOpening = true;
    try {
      await _open();
    } on Object catch (error, trace) {
      warnOnStderr('the tutor did not open: $error\n$trace');
      window.fail();
      await back();
    } finally {
      _isOpening = false;
    }
  }

  Future<void> _open() async {
    if (browser.opener == null) {
      warnOnStderr('no program opens a page; the lock stays');
      return window.fail();
    }
    final isHeld = isProduction && await hold.ready();
    if (!await window.suspend(held: isHeld)) return window.fail();
    _isAway = true;
    // The credit may come at any time: then nothing may take the screen.
    if (window.closing) return;
    final hasStarted = isHeld && await hold.start(() => unawaited(_lost()));
    if (window.closing) return hold.stop();
    if (!hasStarted && !await _openPlain()) return await back();
    // A hold that ended at once may have brought the lock back.
    if (_isAway) window.showStrip(() => strip(this));
  }

  /// The browser, on a PC that is open, with its consoles.
  Future<bool> _openPlain() async {
    await window.freeConsoles();
    if (window.closing) return false;
    final isOpen = await browser.open();
    if (!isOpen) window.fail();
    return isOpen;
  }

  Future<void> _lost() async {
    if (!_isAway || window.closing) return;
    if (!await _openPlain()) await back();
  }

  /// Puts the lock back on the screen.
  Future<void> back() async {
    _isAway = false;
    hold.stop();
    await window.resume();
  }

  /// Ends the evening: no more locks tonight, and the night lockdown comes.
  Future<void> endEvening() async {
    // The credit came first: the evening goes on to its next lock.
    if (window.closing) return;
    _exitCode = EveningExit.endEvening;
    await window.close();
  }
}
