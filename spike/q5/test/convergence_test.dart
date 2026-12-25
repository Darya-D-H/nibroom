// Test B: random sessions with every kind of edit.
import 'dart:math';
import 'dart:typed_data';

import 'package:q5_spike/board.dart';
import 'package:test/test.dart';

/// Every letter typed is unique, so a lost or doubled one shows up.
class Letters {
  var _next = 0xE000;
  final typed = <int, int>{}; // letter -> peer who typed it
  final gone = <int>{}; // erased, or undone by its author
  final erasedBy = <int, Set<int>>{};

  String next(int peer) {
    typed[_next] = peer;
    return String.fromCharCode(_next++);
  }
}

List<int> written(Board b) => [
  for (final id in b.elements.keys)
    if (b.raw(id).toJson()['text'] case final String t) ...t.codeUnits,
];

(int, int) run(int seed, {required bool undo}) {
  final r = Random(seed);
  final boards = [Board(1), Board(2), Board(3)];
  final updates = <Uint8List>[], created = <String>{}, letters = Letters();
  var undos = 0;
  for (final b in boards) {
    b.doc.subscribeLocalUpdates(updates.add);
  }
  for (var i = 0; i < 80; i++) {
    final peer = r.nextInt(3), b = boards[peer], seen = b.visible();
    final notes = [...seen.where((e) => e.text != null)];
    final before = written(b).toSet();
    final k = r.nextInt(undo ? 15 : 12);
    if (k < 2 || seen.isEmpty) {
      final type = (v1Types.toList()..shuffle(r)).first;
      created.add(
        b.create(
          type,
          {
            if (type == 'stroke') 'points': pack([i, i, 0, 1]),
          },
          id: '$i'.padLeft(32, '0'),
          text: ['sticky', 'text'].contains(type) ? letters.next(peer) : '',
        ),
      );
      continue;
    }
    final e = seen[r.nextInt(seen.length)];
    switch (k) {
      case 2:
        b.set([e.id], {'color': i});
      case 3:
        b.set(seen.take(3).map((e) => e.id), {
          'pos': [i, -i],
        });
      case 4:
        b.set(
          [e.id],
          {
            'pos': [i, i],
            'size': [i + 1, i + 2],
          },
        );
      case 5:
        b.delete(e.id);
      case 6:
        [b.toFront, b.toBack, b.forward, b.backward][r.nextInt(4)](e.id);
      case 7 || 8 when notes.isNotEmpty:
        final n = notes[r.nextInt(notes.length)];
        b.type(n.id, r.nextInt(n.text!.length + 1), letters.next(peer));
      case 9 when notes.isNotEmpty:
        final n = notes[r.nextInt(notes.length)];
        if (n.text!.isNotEmpty) {
          final at = r.nextInt(n.text!.length);
          (letters.erasedBy[n.text!.codeUnitAt(at)] ??= {}).add(peer);
          b.erase(n.id, at, 1);
        }
      case 12 || 13 || 14:
        k == 14 ? b.redo() : b.undo();
        undos++;
        final now = written(b).toSet();
        for (final c in before.difference(now)) {
          // Redoing an erase removes a letter by someone else again.
          expect(
            letters.typed[c] == peer || letters.erasedBy[c]!.contains(peer),
            isTrue,
            reason: 'seed $seed: undo removed text by someone else',
          );
        }
      default:
        final to = boards[r.nextInt(3)];
        if (to != b) to.apply(b.updates(to.version));
        continue;
    }
    letters.gone.addAll(before.difference(written(b).toSet()));
  }
  for (var pass = 0; pass < 2; pass++) {
    for (final a in boards) {
      for (final b in boards) {
        if (a != b) b.apply(a.updates(b.version));
      }
    }
  }
  final late = Board(9);
  [
      ...updates,
      for (final u in updates)
        if (r.nextInt(4) == 0) u,
    ]
    ..shuffle(r)
    ..forEach(late.apply);
  final end = boards[0], state = end.state();
  for (final b in [boards[1], boards[2], late]) {
    expect(b.state(), state, reason: 'seed $seed: boards differ');
  }
  final order = end.order.toList();
  expect(
    order.toSet().length,
    order.length,
    reason: 'seed $seed: an id is in the order twice',
  );
  expect({...order}, created, reason: 'seed $seed: an element left the order');
  expect(
    {...end.elements.keys},
    created,
    reason: 'seed $seed: an element is gone',
  );
  final all = written(end),
      keep = {...letters.typed.keys}.difference(letters.gone);
  expect(
    keep.difference(all.toSet()),
    isEmpty,
    reason: 'seed $seed: text was lost',
  );
  final once = <int>{}, doubled = {...all.where((c) => !once.add(c))};
  for (final c in doubled) {
    expect(
      letters.erasedBy[c]?.length ?? 0,
      greaterThan(1),
      reason:
          'seed $seed: a letter is doubled that two people did not both erase',
    );
  }
  return (undos, doubled.length);
}

void main() {
  test('B 200 random sessions', () {
    var doubled = 0;
    for (var seed = 0; seed < 200; seed++) {
      doubled += run(seed, undo: false).$2;
    }
    expect(doubled, 0);
  });
  test('B 200 random sessions with undo and redo', () {
    var undos = 0, doubled = 0;
    for (var seed = 0; seed < 200; seed++) {
      final (u, d) = run(seed, undo: true);
      undos += u;
      doubled += d;
    }
    print('$undos undos and redos, $doubled letters doubled');
  });
}
