import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';

import 'board.dart';

/// Ephemeral state: one store per member, and each member writes only its own.
/// The connection says who sent a message, never the message itself.
class Presence {
  Presence(this.me, {this.timeout = const Duration(days: 365)});
  final String me;

  /// Loro compares the sender's clock with ours, so this must be very long.
  final Duration timeout;
  static const chunk = 128;

  late EphemeralStore mine = EphemeralStore(timeout: timeout);
  final others = <String, EphemeralStore>{};
  final _sinceWrite = Stopwatch()..start();
  var _chunks = 0;

  /// Loro drops a second write to one key within the same millisecond. Wait on
  /// a stopwatch: on Windows, Dart's own clock can lag behind Loro's.
  void _write(void Function() change) {
    while (_sinceWrite.elapsedMilliseconds < 2) {}
    change();
    _sinceWrite.reset();
  }

  Uint8List put(String key, Object? value) {
    _write(() => mine.set(key, value));
    return mine.encode(key);
  }

  /// Sends the stroke in progress. Only the last, unfinished chunk is repeated.
  List<Uint8List> draw(String id, Map<String, Object?> style, List<num> xy) {
    final out = <Uint8List>[];
    if (_chunks == 0) out.add(put('draft', {'id': id, ...style}));
    final n = (xy.length / 2 / chunk).ceil();
    for (var i = _chunks == 0 ? 0 : _chunks - 1; i < n; i++) {
      final end = (i + 1) * chunk * 2;
      out.add(
        put(
          'draft/$i',
          pack(xy.sublist(i * chunk * 2, end > xy.length ? xy.length : end)),
        ),
      );
    }
    _chunks = n;
    return out;
  }

  List<Uint8List> endDraw() {
    final keys = ['draft', for (var i = 0; i < _chunks; i++) 'draft/$i'];
    _chunks = 0;
    _write(() => keys.forEach(mine.delete));
    return keys.map(mine.encode).toList();
  }

  Uint8List everything() => mine.encodeAll();

  void receive(String member, Uint8List message) =>
      (others[member] ??= EphemeralStore(timeout: timeout)).apply(message);
  void left(String member) => others.remove(member)?.dispose();

  Object? of(String member, String key) => others[member]?.get(key);

  /// Strokes others are drawing, without those already on the board.
  Map<String, List<double>> drafts(Board board) {
    final done = {for (final e in board.visible()) e.id};
    final out = <String, List<double>>{};
    for (final s in others.values) {
      final d = s.get('draft');
      if (d is! Map || d['id'] is! String || done.contains(d['id'])) continue;
      final xy = <double>[];
      for (var i = 0; unpack(s.get('draft/$i')) != null; i++) {
        xy.addAll(unpack(s.get('draft/$i'))!);
      }
      out[d['id'] as String] = xy;
    }
    return out;
  }
}

/// Rewrites the timestamps in [message], as if the sender's clock were wrong.
/// Loro stores them as zigzag varints; the length doesn't change.
Uint8List shiftClock(Uint8List message, Duration by) {
  final out = Uint8List.fromList(message);
  final now = DateTime.now().millisecondsSinceEpoch;
  var found = 0;
  for (var i = 0; i + 6 <= out.length; i++) {
    var v = 0;
    for (var k = 0; k < 6; k++) {
      v |= (out[i + k] & 0x7f) << (7 * k);
    }
    if (out[i + 5] >= 0x80 || (v ~/ 2 - now).abs() > 60000) continue;
    if ([0, 1, 2, 3, 4].any((k) => out[i + k] < 0x80)) continue;
    v = (v ~/ 2 + by.inMilliseconds) * 2;
    for (var k = 0; k < 6; k++) {
      out[i + k] = ((v >> (7 * k)) & 0x7f) | (k < 5 ? 0x80 : 0);
    }
    found++;
    i += 5;
  }
  if (found == 0) throw StateError('no timestamp found');
  return out;
}
