/// `chmod` without a process of its own: one takes longer than the write.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

const _hisAlone = 0x180; // 0600
const _program = 0x1ed; // 0755

@Native<Int Function(Pointer<Uint8>, UnsignedInt)>(
  symbol: 'chmod',
  isLeaf: true,
)
external int _chmod(Pointer<Uint8> path, int mode);

/// Lets nobody but the owner read or write [file].
void makePrivate(File file) => _change(file, _hisAlone);

/// Lets everybody run [file], and only the owner write it.
void makeExecutable(File file) => _change(file, _program);

void _change(File file, int mode) {
  final name = Uint8List.fromList([...utf8.encode(file.path), 0]);
  if (_chmod(name.address, mode) != 0) {
    throw FileSystemException(
      'chmod ${mode.toRadixString(8)} failed',
      file.path,
    );
  }
}
