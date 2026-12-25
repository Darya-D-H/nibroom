import 'dart:typed_data';

import 'package:q5_spike/board.dart';
import 'package:test/test.dart';

void sync(Board a, Board b, {bool sameTypes = true}) {
  final toB = a.updates(b.version), toA = b.updates(a.version);
  b.apply(toB);
  a.apply(toA);
  expect(b.doc.toJson(), a.doc.toJson(), reason: 'boards differ after syncing');
  if (sameTypes) expect(b.state(), a.state());
}

/// Two members holding the same board, made by A.
(Board, Board) pair(void Function(Board) setUp, {bool swap = false}) {
  final a = Board(swap ? 2 : 1), b = Board(swap ? 1 : 2);
  setUp(a);
  sync(a, b);
  return (a, b);
}

/// Runs both edits at the same time, under both peer orders, and delivers them
/// to two more members in opposite orders. [result] sees the merged board.
void race(
  void Function(Board) setUp,
  void Function(Board) editA,
  void Function(Board) editB,
  void Function(Board merged) result,
) {
  for (final swap in [false, true]) {
    final (a, b) = pair(setUp, swap: swap);
    final start = a.version, base = a.updates();
    editA(a);
    editB(b);
    final fromA = a.updates(start), fromB = b.updates(start);
    sync(a, b);
    for (final order in <List<Uint8List>>[
      [base, fromA, fromB],
      [fromB, base, fromA, fromB],
    ]) {
      final late = Board(9);
      order.forEach(late.apply);
      expect(late.state(), a.state(), reason: 'delivery order matters');
    }
    result(a);
  }
}

Element only(Board b) => b.visible().single;
Element? find(Board b, String id) =>
    b.visible().where((e) => e.id == id).firstOrNull;
String ids(Board b) => b.visible().map((e) => e.id).join();
void letters(Board b) {
  for (final (i, t) in ['rect', 'sticky', 'stroke', 'text', 'arrow'].indexed) {
    b.create(t, {
      if (t == 'stroke') 'points': pack([0, 0, 1, 1]),
    }, id: 'abcde'[i]);
  }
}
