// Spike code for docs/design/Q10-persistence.md: not reviewed, not for release.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:q5_spike/board.dart';

import 'store.dart';

const maxFile = 500 << 20, maxBoard = 200 << 20, maxManifest = 64 << 10;
const maxEntries = 10000, maxElements = 100000, maxDepth = 64;

class ImportRefused implements Exception {
  ImportRefused(this.reason);
  final String reason;
  @override
  String toString() => 'ImportRefused: $reason';
}

String hex(List<int> b) =>
    [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();

void writeSafely(String path, List<int> data) {
  final tmp = File('$path.tmp')..writeAsBytesSync(data, flush: true);
  tmp.renameSync(path);
}

void exportNibroom(OpenBoard b, String path, {String title = ''}) {
  final manifest = {'format': 1, 'boardId': hex(b.id), 'title': title};
  writeSafely(
    path,
    ZipEncoder().encodeBytes(
      Archive()
        ..add(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
        ..add(ArchiveFile.bytes('board.loro', b.board.updates())),
    ),
  );
}

typedef Imported = ({Uint8List boardId, String title, Board board});

/// Reads a file from a stranger. Changes nothing: the caller saves the result.
Imported readNibroom(String path) => _refuseAll(() {
  if (File(path).lengthSync() > maxFile) throw ImportRefused('too large');
  final input = InputMemoryStream(File(path).readAsBytesSync());
  final files = <String, ZipFile>{};
  // The directory only. ZipDecoder already unpacks entries marked as links.
  for (final h in ZipDirectory().headers(input, verify: true)) {
    final name = h.filename;
    final limit = switch (name) {
      'manifest.json' => maxManifest,
      'board.loro' => maxBoard,
      _
          when name.startsWith('assets/') &&
              assetName.hasMatch(name.substring(7)) =>
        maxFile,
      _ => throw ImportRefused('unexpected file'),
    };
    if (files.containsKey(name) || files.length >= maxEntries) {
      throw ImportRefused('unexpected file');
    }
    files[name] = h.file!..verify = true;
    if (h.file!.uncompressedSize > limit) throw ImportRefused('too large');
  }
  // The library stops at the size the zip states, which was checked above.
  Uint8List unpack(String name) {
    final f = files[name] ?? (throw ImportRefused('$name is missing'));
    final out = OutputMemoryStream();
    f.decompress(out);
    return out.getBytes();
  }

  final manifest = jsonDecode(utf8.decode(unpack('manifest.json')));
  if (manifest case {
    'format': final int format,
    'boardId': final String id,
    'title': final String title,
  } when RegExp(r'^[0-9a-f]{32}$').hasMatch(id) && title.length <= 200) {
    if (format > 1) throw ImportRefused('Please update Nibroom');
    final board = Board(freshPeer());
    if (board.doc.import(unpack('board.loro')).pending != null) {
      throw ImportRefused('incomplete board');
    }
    board.visible();
    return (
      boardId: Uint8List.fromList([
        for (var i = 0; i < 32; i += 2)
          int.parse(id.substring(i, i + 2), radix: 16),
      ]),
      title: title,
      board: board,
    );
  }
  throw ImportRefused('damaged manifest');
});

/// JSON from a stranger. The caller always saves it as a new board.
Board readJson(String text) => _refuseAll(() {
  if (text.length > maxBoard) throw ImportRefused('too large');
  final json = jsonDecode(text) as Map<String, Object?>;
  if (json['schema'] != 1) throw ImportRefused('Please update Nibroom');
  final elements = json['elements']! as List;
  if (elements.length > maxElements) throw ImportRefused('too many elements');
  final ids = <String>{};
  for (final e in elements) {
    if (e case {'id': final String id, 'type': String _} when ids.add(id)) {
      _checkDepth(e, 0);
    } else {
      throw ImportRefused('damaged element');
    }
  }
  return Board(freshPeer())
    ..importJson(json)
    ..visible();
});

void _checkDepth(Object? v, int depth) {
  if (depth > maxDepth) throw ImportRefused('nested too deeply');
  final inner = v is Map ? v.values : (v is List ? v : const <Object?>[]);
  for (final x in inner) {
    _checkDepth(x, depth + 1);
  }
}

T _refuseAll<T>(T Function() read) {
  try {
    return read();
  } on ImportRefused {
    rethrow;
  } on Object catch (e) {
    throw ImportRefused('damaged file (${e.runtimeType})');
  }
}
