/// What all model calls of one server share.
library;

import 'dart:math';

import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/outage.dart';

/// The faults, the outages and the log behind each model call.
class ModelHost {
  /// For one server; [random] mixes the answers to tap.
  new({
    required this.faults,
    required this.outages,
    required this.warn,
    Random? random,
  }) : random = random ?? Random.secure();

  /// Files what went wrong.
  final ModelFaults faults;

  /// Knows when Claude cannot answer.
  final Outages outages;

  /// Gets one text for each thing that went wrong.
  final void Function(String) warn;

  /// Mixes the answers to tap.
  final Random random;
}
