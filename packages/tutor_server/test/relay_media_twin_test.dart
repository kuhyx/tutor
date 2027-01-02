import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/relay/media_out.dart';
import 'package:tutor_server/src/relay/picture_urls.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'twin.dart';

const _wiki = 'https://commons.wikimedia.org/wiki/';
const _thumb = 'https://upload.wikimedia.org/a/800px-x.jpg';

String _found(Object? info) => jsonEncode({
  'query': {
    'pages': {
      '1': {'title': 'x'},
      '2': {'imageinfo': info},
    },
  },
});

final List<String?> _answers = [
  _found([
    {'thumburl': _thumb},
  ]),
  null,
  _found([
    {'url': 'x'},
  ]),
  'no json',
  _found(<Object?>[]),
  '{}',
];

const _pages = [
  'https://example.com/wiki/File:A.jpg',
  '${_wiki}File:A_b.jpg',
  '${_wiki}File:%C5%BB%C3%B3%C5%82w%20(1)%zz+%FF.png',
  '${_wiki}File:C.svg',
  '${_wiki}File:D.svg',
  '${_wiki}File:A_b.jpg',
  '${_wiki}File:E&F=ż.svg',
  '${_wiki}File:G.svg',
  '${_wiki}File:C.svg',
];

final _pictures = <Json>[
  {},
  {'title': 'ż' * 600, 'author': null, 'licence': 4, 'url': '$_thumb?utm=1'},
  {'url': 'https://thumb.wikimedia.org/a.jpg', 'term': 'a', 'odd': 1},
  {'url': 'https://evil.example/upload.wikimedia.org/'},
  {'page_url': _thumb},
  {
    'page_url': _wiki,
    'crop': [0.1, 0.2, 0.55555, 0.9],
  },
  {
    'crop': [0.5, 0.2, 0.1, 0.9],
  },
  {'crop': 'x'},
];

final _svgs = [
  '<svg><path style="stroke-dasharray:-;fill:none"/></svg>',
  '<svg><path style="stroke-dasharray : - "/></svg>',
  '<svg>< script>x</script></svg>',
  '<svg><FOREIGNOBJECT/></svg>',
  '<svg onload = "x"/>',
  '<svg moon="x"/>',
  '<svg><use href="#a"/><use xlink:href="#b"/></svg>',
  "<svg><use HREF = 'http://x'/></svg>",
  '<svg>${'ż' * 4096}</svg>',
  '<svg>${'x' * 8181}</svg>',
];

String _file(int at) => '${'$at' * 16}-1.svg';

final _messages = <Json>[
  {},
  {'diagrams': null, 'diagram_title': 'x'},
  for (var at = 0; at <= _svgs.length; at++)
    {
      'diagrams': [_file(at)],
      'diagram_title': at.isEven ? 'Ż' * 501 : null,
    },
  {
    'diagrams': ['../${_file(0)}', 7, _file(2), _file(0), _file(1), _file(6)],
  },
];

void main() {
  test('pictures and diagrams go out as in Python', () async {
    final folder = Directory.systemTemp.createTempSync('relay_media');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final (at, svg) in _svgs.indexed) {
      File('${folder.path}/${_file(at)}').writeAsStringSync(svg);
    }
    final python =
        (await askPython('relay_media_twin.py', {
              'answers': _answers,
              'pages': _pages,
              'pictures': _pictures,
              'messages': _messages,
              'folder': folder.path,
            }))!
            as Json;

    final asked = <String>[];
    final urls = PictureUrls(
      File('${folder.path}/cache/urls.json'),
      warn: (_) {},
      fetch: (url) async {
        asked.add(url);
        final said = _answers[(asked.length - 1) % _answers.length];
        return utf8.encode(said ?? (throw const SocketException('away')));
      },
    );
    final mine = {
      'resolved': [for (final page in _pages) await urls.of(page)],
      'asked': asked,
      'cache': urls.file.readAsStringSync(),
      'pictures': [
        for (final raw in _pictures)
          await pictureNode(raw, (page) async => '$page?x'),
      ],
      'diagrams': [
        for (final message in _messages)
          diagramNodes(message, folder, warn: (_) {}),
      ],
    };
    expect(differenceOf(mine, python), isNull);
  });
}
