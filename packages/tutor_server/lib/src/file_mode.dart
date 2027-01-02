/// `chmod` without a process of its own: one takes longer than the write.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

const _hisAlone = 0x180; // 0600

@Native<Int Function(Pointer<Uint8>, UnsignedInt)>(
  symbol: 'chmod',
  isLeaf: true,
)
external int _chmod(Pointer<Uint8> path, int mode);

/// Lets nobody but the owner read or write [file].
void makePrivate(File file) {
  final name = Uint8List.fromList([...utf8.encode(file.path), 0]);
  if (_chmod(name.address, _hisAlone) != 0) {
    throw FileSystemException('chmod 600 failed', file.path);
  }
}
