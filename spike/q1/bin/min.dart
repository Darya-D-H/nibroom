import 'dart:typed_data';
import 'package:yjs_dart/yjs_dart.dart';

/// The two yjs_dart failures with no adapter in between.
void main() {
  final a = Doc()..getText('t')!.insert(0, 'hello world');
  final b = Doc()..getText('t');
  applyUpdate(b, encodeStateAsUpdate(a));
  b.getText('t')!.insert(5, '!');
  print('receive "hello world", insert "!" at 5: "${b.getText('t')}"');

  final src = Doc(), text = src.getText('t')!, updates = <Uint8List>[];
  src.on('update', (dynamic u, dynamic _, dynamic __, dynamic ___) => updates.add(u as Uint8List));
  text..insert(0, 'a')..insert(1, 'b')..insert(2, 'c');
  final dst = Doc()..getText('t');
  try {
    for (final i in [1, 2, 0]) {
      applyUpdate(dst, updates[i]);
    }
    print('updates 2, 3, 1: "${dst.getText('t')}"');
  } catch (e) {
    print('updates 2, 3, 1: throws $e');
  }
}
