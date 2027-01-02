/// The cards about SQL, by the concept of the lesson that earns them.
library;

import 'package:tutor_server/src/sql/card_spec.dart';
import 'package:tutor_server/src/sql/group_cards.dart';
import 'package:tutor_server/src/sql/null_cards.dart';

/// Each concept by its title in the plan of the lessons.
const Map<String, List<SqlCard>> sqlBank = {...nullCards, ...groupCards};
