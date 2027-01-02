/// What stands in for the network and the drawing tools in the lesson test, and
/// a subject of its own.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tutor_server/src/commons.dart';
import 'package:tutor_server/src/diagram.dart';
import 'package:tutor_server/src/images.dart';
import 'package:tutor_server/src/store.dart';

/// Pictures by their first letters, without a network.
class Pictures implements Images {
  @override
  Future<CommonsImage?> find(String term) async {
    if (term.contains('none')) return null;
    if (term.contains('broken')) throw const CommonsRefusal('luck');
    final name = term.substring(0, min(3, term.length));
    return CommonsImage(
      term: term,
      title: '$name.png',
      file: '$name.png',
      author: 'A',
      licence: 'CC',
      licenceUrl: 'l',
      pageUrl: 'https://c/$name',
    );
  }

  @override
  Json block(CommonsImage image) => {'type': 'image', 'source': image.title};

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// Draws nothing, and refuses what is called bad.
class Drawings implements Diagrams {
  @override
  List<String> render(Object? spec) => (spec! as Json)['title'] == 'bad'
      ? throw const DiagramError('no circuit')
      : ['drawn.svg'];

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// Writes a subject that he has not begun, from the one that is there.
void addFresh(Directory root) {
  final from = Directory('${root.path}/subjects/algebra');
  Directory('${root.path}/subjects/fresh').createSync();
  for (final name in ['meta', 'plan', 'cards']) {
    final data =
        jsonDecode(File('${from.path}/$name.json').readAsStringSync()) as Json;
    if (name == 'meta') data['status'] = 'active';
    if (name == 'plan') {
      data['status'] = 'approved';
      for (final module in (data['modules']! as List<Object?>).cast<Json>()) {
        module
          ..['status'] = 'ready'
          ..['requires'] = <Object?>[]
          ..remove('needs')
          ..remove('waiting');
      }
    }
    File('${root.path}/subjects/fresh/$name.json')
        .writeAsStringSync(jsonEncode(data));
  }
}
