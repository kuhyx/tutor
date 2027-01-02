/// A `shader`: a small GLSL program of the model, which the app runs.
///
/// Code that does not compile is shown there, with the compiler's own words.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _maxSource = 4000;
const _maxTitle = 200;

/// What a reply may hold as its `shader`.
const Json shaderSchema = {
  'type': 'object',
  'properties': {
    'title': {'type': 'string'},
    'source': {'type': 'string'},
  },
  'required': ['title', 'source'],
  'additionalProperties': false,
};

/// The `title` and `source` to show; null for none or an unusable one.
Json? cleanShader(Object? raw, {required void Function(String) warn}) {
  if (raw is! Json) return null;
  final said = raw['source'];
  if (said is! String) return null;
  // A model that escapes twice writes `\\n`; GLSL has no use for a backslash.
  final source = pythonStrip(
    said.replaceAll(r'\n', '\n').replaceAll('\u0000', ''),
  );
  if (source.isEmpty) return null;
  if (lengthOf(source) > _maxSource) {
    warn('shader dropped: ${lengthOf(source)} characters');
    return null;
  }
  return {
    'title': firstChars(splitWords(textOr(raw['title'])).join(' '), _maxTitle),
    'source': source,
  };
}
