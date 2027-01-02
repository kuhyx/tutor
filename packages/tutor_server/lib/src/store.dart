/// What the learner has mastered and what was said, kept across sessions.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';

/// A JSON object.
typedef Json = Map<String, Object?>;

/// The data folder of the tutor; `TUTOR_DATA` moves it.
Directory dataDir([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final said = env['TUTOR_DATA'] ?? '';
  return Directory(said.isEmpty ? '${env['HOME']}/.local/share/tutor' : said);
}

/// [moment] as `datetime.now(UTC).isoformat(timespec="seconds")`.
String isoSeconds(DateTime moment) =>
    '${moment.toUtc().toIso8601String().substring(0, 19)}+00:00';

/// `progress.json`, and one transcript file for each session.
class Store {
  /// Below [root]; the folder is made at the first write.
  new(this.root, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// The data folder.
  final Directory root;

  final DateTime Function() _clock;

  String get _now => isoSeconds(_clock());

  /// The file with all that is known of the learner.
  File get progressFile => File('${root.path}/progress.json');

  /// The folder of the transcripts.
  Directory get sessions => Directory('${root.path}/sessions');

  /// The transcript of the session [id].
  File transcript(String id) => File('${sessions.path}/$id.jsonl');

  /// What is saved, or an empty one before the first session.
  ///
  /// A broken file throws: an empty one in its place would be saved next.
  Json progress() {
    final file = progressFile;
    final read = file.existsSync()
        ? pythonJsonDecodeBytes(file.readAsBytesSync())
        : null;
    final data = read is Json ? read : <String, Object?>{};
    return data
      ..putIfAbsent('mastered', () => <String, Object?>{})
      ..putIfAbsent('cards_done', () => <String, Object?>{});
  }

  /// The names of the mastered concepts, oldest first.
  List<String> mastered() => [..._part(progress(), 'mastered').keys];

  /// Marks [concepts] as mastered and gives those that are new.
  List<String> master(Iterable<String> concepts, String card, String session) {
    final data = progress();
    final known = _part(data, 'mastered');
    final fresh = [
      for (final concept in concepts)
        if (!known.containsKey(concept)) concept,
    ];
    for (final concept in fresh) {
      known[concept] = {'at': _now, 'card': card, 'session': session};
    }
    if (fresh.isNotEmpty) _save(data);
    return fresh;
  }

  /// Marks a card as understood.
  void finishCard(String card, String session) {
    final data = progress();
    _part(data, 'cards_done')[card] = {'at': _now, 'session': session};
    _save(data);
  }

  /// Takes a card out of the done ones again: kuhy may say so by hand.
  void unfinishCard(String card) {
    final data = progress();
    if (_part(data, 'cards_done').remove(card) != null) _save(data);
  }

  /// The sessions that he hid from History: id to `{"at": time}`.
  Json archived() => switch (progress()['archived']) {
    final Json found => found,
    _ => {},
  };

  /// Hides a session from History; its transcript and credit stay.
  void archive(String session) {
    final data = progress();
    final hidden = _part(data, 'archived');
    if (hidden.containsKey(session)) return;
    hidden[session] = {'at': _now};
    _save(data);
  }

  /// Whether the repair [name], which runs once, ran on this folder.
  bool isRepaired(String name) =>
      pythonTruthOf(_part(progress(), 'repairs')[name]);

  /// Notes that the repair [name] ran.
  void markRepaired(String name) {
    final data = progress();
    _part(data, 'repairs')[name] = _now;
    _save(data);
  }

  /// More fields for each line; the phone sets its own.
  Json stamp() => {};

  /// Adds one event to the transcript of [session].
  void log(String session, Json event) {
    final line = pythonJsonEncode({
      'logged_at': _now,
      ...stamp(),
      ...event,
    }, ascii: false);
    transcript(session)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('$line\n', mode: FileMode.append);
  }

  static Json _part(Json data, String name) =>
      data.putIfAbsent(name, () => <String, Object?>{})! as Json;

  void _save(Json data) {
    root.createSync(recursive: true);
    File('${root.path}/progress.tmp')
      ..writeAsStringSync(pythonJsonEncode(data, indent: 1, ascii: false))
      ..renameSync(progressFile.path);
  }
}
