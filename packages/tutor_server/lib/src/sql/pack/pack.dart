/// The drills that were written by hand for the test on MySQL with a clock.
///
/// Each is saved only after its solution ran on a new MySQL, so what it
/// expects comes from there and never from these files.
library;

import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/pack/dates.dart';
import 'package:tutor_server/src/sql/pack/groups.dart';
import 'package:tutor_server/src/sql/pack/joins.dart';
import 'package:tutor_server/src/sql/pack/numbers.dart';
import 'package:tutor_server/src/sql/pack/pivot.dart';
import 'package:tutor_server/src/sql/pack/strings.dart';
import 'package:tutor_server/src/sql/pack/window.dart';

/// All of them.
List<DrillSpec> get drillPack => [
  ...pivotDrills, ...datesDrills, ...numbersDrills, ...joinsDrills, //
  ...groupsDrills, ...windowDrills, ...stringsDrills,
];

/// Saves the [drillPack] and tells each to [say]; gives how many were refused.
Future<int> savePack(DrillDesk desk, void Function(String line) say) async {
  await desk.start();
  var refused = 0;
  for (final spec in drillPack) {
    try {
      say('${await desk.save(spec)} ${spec.topic} ${spec.kind}');
    } on SpecError catch (error) {
      refused++;
      say('REFUSED ${spec.title}: ${error.message}');
    }
  }
  return refused;
}
