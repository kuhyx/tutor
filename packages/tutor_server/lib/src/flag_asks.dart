/// What a flag can ask for that is more than cards: a module or a subject to
/// learn first.
///
/// Fixes of different modules run side by side, so each ask is checked against
/// what the model was shown. When a module or a subject came since, the ask
/// goes back: two fixes never add the same thing.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/flag_scan.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/plan_insert.dart';
import 'package:tutor_server/src/plan_requests.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_needs.dart';

/// The two asks in the form of a fix.
final Json askForms = {
  'module': objectForm({'title': textForm, 'summary': textForm}),
  'subject': objectForm({'id': textForm, 'goal': textForm}),
};

/// The rules for them.
const askRules =
    '- `module`: title "" unless a flag asks for more than a few cards can '
    'teach, e.g. a topic to learn first. Then a NEW module goes in right '
    "before this card's module and is taught first: its title, and a summary "
    'of what its cards must teach (the card writer reads it). Never one the '
    "subject's modules (listed below) already cover.\n"
    '- `subject`: both "" unless a flag asks to learn a whole field first, '
    'one that is a subject of its own (e.g. Lean 4 before Lean proofs). '
    '`id`: an existing subject (listed below) that teaches it, or '
    "`subject/module` for just the module of it this card's module needs; "
    "else `goal`: the new subject's goal, in the learner's words. This "
    "card's module then waits until the learner has learnt it.\n"
    'Still fix the card as far as one card can.';

/// The text [name] of an answer.
String saidIn(Object? answer, String name) => switch (answer) {
  final Json fields => switch (fields[name]) {
    final String text => text,
    _ => '',
  },
  _ => '',
};

/// What was added for an ask; each is empty when it asked for nothing.
typedef Added = ({String need, String title, String module});

/// Does what flags ask beside cards.
class FlagAsks {
  /// For the subjects of [all].
  const new(this.all);

  /// The subjects.
  final Curriculum all;

  List<Module> _modules(String subject) =>
      all.subjects.plan(subject)?.modules ?? const [];

  /// The plans as parts of the prompt; notes in [flagged] what they show.
  List<String> parts(Flagged flagged) {
    final modules = _modules(flagged.subject);
    final others = [
      for (final one in all.subjects.subjects())
        if (one != flagged.subject) one,
    ];
    flagged
      ..shownModules = {for (final one in modules) one.id}
      ..shownSubjects = {flagged.subject, ...others};
    final mine = pythonJsonEncode([
      for (final one in modules)
        {'id': one.id, 'title': one.title, 'summary': one.summary},
    ], ascii: false);
    final theirs = pythonJsonEncode({
      for (final one in others)
        one: {
          'goal': all.subjects.needMeta(one).goal,
          'modules': [for (final it in _modules(one)) '${it.id}: ${it.title}'],
        },
    }, ascii: false);
    return [
      "The subject's modules, in teaching order:\n$mine",
      "The learner's other subjects:\n$theirs",
    ];
  }

  /// The subject, or the module of one, that has to come first.
  Future<String> _needOf(Flagged flagged, Object? ask) async {
    final ref = pythonStrip(saidIn(ask, 'id'));
    if (ref.isNotEmpty) {
      final (subject, module) = splitNeed(ref);
      final isKnown =
          subject != flagged.subject &&
          flagged.shownSubjects.contains(subject) &&
          (module.isEmpty || _modules(subject).any((one) => one.id == module));
      if (isKnown) return ref;
      throw bad(
        'subject.id ${reprOf(ref)} is not another subject (or its module) '
        'listed',
      );
    }
    final goal = oneLine(saidIn(ask, 'goal'));
    if (goal.isEmpty) return '';
    // `create` writes the subject before it waits for the model, so a second
    // fix sees it here.
    final gained = [
      for (final one in all.subjects.subjects())
        if (!flagged.shownSubjects.contains(one)) one,
    ];
    if (gained.isNotEmpty) {
      throw RequestError(
        .planConflict,
        'new subjects ${reprOf(gained)} came meanwhile; ask again only if none '
        'fits',
      );
    }
    final made = await PlanRequests(all).create({'text': goal});
    return made['subject']! as String;
  }

  /// Adds what the answer [reply] asks for.
  Future<Added> apply(Flagged flagged, Json reply) async {
    final Flagged(:subject, :module) = flagged;
    final need = await _needOf(flagged, reply['subject']);
    if (need.isNotEmpty) addNeed(all.subjects, subject, module, need);
    final title = oneLine(saidIn(reply['module'], 'title'));
    return (
      need: need,
      title: title,
      module: title.isEmpty
          ? ''
          : insertModule(
              all,
              subject,
              before: module,
              title: title,
              summary: saidIn(reply['module'], 'summary'),
              seen: flagged.shownModules,
            ),
    );
  }
}
