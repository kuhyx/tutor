/// Whether the app can run a shader: its loops, and the GLSL compiler.
library;

import 'dart:convert';
import 'dart:io';

const _tool = 'glslangValidator';

// What the app gives each shader (`runnable` in its `shader_run.dart`).
const _uniforms = {
  'u_resolution': 'vec2',
  'u_time': 'float',
  'u_mouse': 'vec2',
};
final _openLoop = RegExp(r'\b(while|do)\b|\bfor\s*\([^;)]*;\s*;');
final _comment = RegExp(r'//[^\n]*|/\*.*?\*/', dotAll: true);

/// Why the app cannot run [source]; empty when it can, or when this PC has no
/// compiler ([program], for a test).
Future<String> shaderError(String source, {String program = _tool}) async {
  final bare = source.replaceAll(_comment, '');
  if (_openLoop.hasMatch(bare)) {
    return 'loops must be `for` with a constant end';
  }
  final head = [
    '#version 100',
    'precision highp float;',
    for (final MapEntry(key: name, value: kind) in _uniforms.entries)
      if (!RegExp('uniform\\s+\\w+(\\s+\\w+)?\\s+$name\\b').hasMatch(bare))
        'uniform $kind $name;',
  ];
  final Process compiler;
  try {
    compiler = await Process.start(program, ['--stdin', '-S', 'frag']);
  } on ProcessException {
    return '';
  }
  compiler.stderr.drain<void>().ignore();
  compiler.stdin.done.ignore();
  compiler.stdin.write([...head, source].join('\n'));
  compiler.stdin.close().ignore();
  final said = compiler.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .toList();
  final ended = await compiler.exitCode.timeout(
    const Duration(seconds: 30),
    onTimeout: () {
      compiler.kill(.sigkill);
      return -1;
    },
  );
  if (ended == 0) return '';
  final errors = (await said).where((line) => line.startsWith('ERROR:'));
  return errors.take(3).join('; ');
}
