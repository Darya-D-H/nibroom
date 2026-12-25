// Tests A, C, D, E, F and I of the Q5 spike, plus hostile values and export.
import 'dart:convert';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q5_spike/board.dart';
import 'package:test/test.dart';

import 'util.dart';

void stroke(Board b) => b.create('stroke', {
  'points': pack([0, 0, 5, 5]),
  'color': 1,
}, id: 'n');
void note(Board b) => b.create('sticky', {'color': 1}, id: 'n', text: 'hello');

void main() {
  group('A concurrent edits', () {
    test(
      'different fields: both kept',
      () => race(
        note,
        (a) => a.set(['n'], {'color': 2}),
        (b) => b.set(
          ['n'],
          {
            'pos': [5, 6],
          },
        ),
        (m) {
          expect(only(m).fields['color'], 2);
          expect(only(m).pos, [5, 6]);
        },
      ),
    );
    test(
      'same field: one wins',
      () => race(
        note,
        (a) => a.set(['n'], {'color': 2}),
        (b) => b.set(['n'], {'color': 3}),
        (m) => expect(only(m).fields['color'], anyOf(2, 3)),
      ),
    );
    test(
      'stroke points against color: both kept',
      () => race(
        stroke,
        (a) => a.set(
          ['n'],
          {
            'points': pack([9, 9, 8, 8]),
          },
        ),
        (b) => b.set(['n'], {'color': 3}),
        (m) {
          expect(only(m).points, [9, 9, 8, 8]);
          expect(only(m).fields['color'], 3);
        },
      ),
    );
    test(
      'delete against edit: stays deleted, edit kept inside',
      () => race(
        note,
        (a) => a.delete('n'),
        (b) => b
          ..set(['n'], {'color': 7})
          ..type('n', 5, ' world'),
        (m) {
          expect(m.visible(), isEmpty);
          expect(m.raw('n').toJson(), containsPair('color', 7));
          expect('${m.textOf('n')}', 'hello world');
          expect(m.selected(['n']), isEmpty);
        },
      ),
    );
    test(
      'two moves: one whole position wins',
      () => race(
        note,
        (a) => a.set(
          ['n'],
          {
            'pos': [1, 2],
          },
        ),
        (b) => b.set(
          ['n'],
          {
            'pos': [3, 4],
          },
        ),
        (m) => expect(only(m).pos, anyOf(equals([1, 2]), equals([3, 4]))),
      ),
    );
    test(
      'move against resize: both kept',
      () => race(
        note,
        (a) => a.set(
          ['n'],
          {
            'pos': [1, 2],
          },
        ),
        (b) => b.set(
          ['n'],
          {
            'size': [30, 40],
          },
        ),
        (m) {
          expect(only(m).pos, [1, 2]);
          expect(only(m).size, [30, 40]);
        },
      ),
    );
  });

  group('C undo', () {
    test('one edit, nobody else involved', () {
      final a = Board(1);
      note(a);
      a.set(['n'], {'color': 2});
      expect(a.undo(), isTrue);
      expect(only(a).fields['color'], 1);
      a.redo();
      expect(only(a).fields['color'], 2);
    });
    test('moving several elements is one step', () {
      final a = Board(1);
      letters(a);
      a.set(
        ['a', 'b', 'c'],
        {
          'pos': [9, 9],
        },
      );
      a.undo();
      expect(a.visible().map((e) => '${e.pos}').toSet(), {'[0.0, 0.0]'});
    });
    test('after a disconnect and reconnect', () {
      final (a, b) = pair(note);
      a.set(['n'], {'color': 2});
      b.type('n', 5, '!');
      a.type('n', 0, '>');
      sync(a, b);
      a
        ..undo()
        ..undo();
      sync(a, b);
      expect(only(b).fields['color'], 1);
      expect(only(b).text, 'hello!');
    });
    test('after the app restarts: nothing to undo, nothing lost', () {
      final a = Board(1);
      note(a);
      final again = Board(5)..apply(a.updates());
      expect(again.undo(), isFalse);
      expect(again.visible().length, 1);
    });
    test('after remote edits elsewhere and on the same element', () {
      final (a, b) = pair(letters);
      a.set(
        ['a'],
        {
          'pos': [5, 5],
        },
      );
      b
        ..set(['b'], {'color': 4})
        ..set(['a'], {'color': 6});
      sync(a, b);
      a.undo();
      sync(a, b);
      expect(find(b, 'a')!.pos, [0, 0]);
      expect(find(b, 'a')!.fields['color'], 6);
      expect(find(b, 'b')!.fields['color'], 4);
    });
    test('a field someone changed since keeps their value', () {
      final (a, b) = pair(note);
      a.set(['n'], {'color': 2});
      sync(a, b);
      b.set(['n'], {'color': 3});
      sync(a, b);
      a.undo();
      sync(a, b);
      expect(b.raw('n')['color'], 3);
    });
    test('create, while someone types in it: redo brings their text back', () {
      final (a, b) = pair(note);
      b.type('n', 5, ' world');
      expect(a.undo(), isTrue);
      expect(a.visible(), isEmpty);
      sync(a, b);
      expect(b.visible(), isEmpty);
      a.redo();
      sync(a, b);
      expect(only(b).text, 'hello world');
    });
    test('create arrives in two parts: nobody sees the first alone', () {
      final a = Board(1), b = Board(2), seen = <int>[];
      a.doc.subscribeLocalUpdates((u) {
        b.apply(u);
        seen.add(b.visible().length);
      });
      note(a);
      expect(seen, [0, 1]);
    });
    test('delete: the element returns to its place with everyone\'s edits', () {
      final (a, b) = pair(letters);
      a.delete('b');
      b.type('b', 0, 'kept');
      sync(a, b);
      expect(ids(b), 'acde');
      a.undo();
      sync(a, b);
      expect(ids(b), 'abcde');
      expect(find(b, 'b')!.text, 'kept');
    });
    test('typing is one step, until someone else interrupts', () {
      final (a, b) = pair(note);
      a
        ..startTyping()
        ..type('n', 5, 'x')
        ..type('n', 6, 'y')
        ..endTyping()
        ..undo();
      expect(only(a).text, 'hello');
      sync(a, b);
    });
  });

  group('D z-order', () {
    test('holds ids only', () {
      final a = Board(1);
      letters(a);
      expect(a.order.toList(), 'abcde'.split(''));
    });
    test(
      'different elements reordered at once',
      () => race(
        letters,
        (a) => a.toFront('a'),
        (b) => b.toBack('e'),
        (m) => expect(ids(m), 'ebcda'),
      ),
    );
    test(
      'same element reordered at once: one move wins, no duplicate',
      () => race(letters, (a) => a.toFront('b'), (b) => b.toBack('b'), (m) {
        expect(ids(m), anyOf('acdeb', 'bacde'));
        expect(m.order.length, 5);
      }),
    );
    test('delete during reorder, then undo the delete', () {
      final (a, b) = pair(letters);
      a.toFront('a');
      b.delete('c');
      sync(a, b);
      expect(ids(a), 'bdea');
      b.undo();
      sync(a, b);
      expect(ids(a), 'bcdea');
    });
    test(
      'reorder and delete the same element',
      () => race(
        letters,
        (a) => a.toFront('b'),
        (b) => b.delete('b'),
        (m) => expect(ids(m), 'acde'),
      ),
    );
    test(
      'add during reorder',
      () => race(
        letters,
        (a) => a.toFront('a'),
        (b) => b.create('rect', {}, id: 'X'),
        (m) => expect(ids(m), anyOf('bcdeXa', 'bcdeaX')),
      ),
    );
    test('forward and backward skip hidden elements, any type passes any', () {
      final a = Board(1);
      letters(a);
      a
        ..delete('b')
        ..forward('a');
      expect(ids(a), 'cade');
      a.backward('e');
      expect(ids(a), 'caed');
      a.forward('d');
      expect(ids(a), 'caed');
    });
    test('undo a move that someone else has since replaced', () {
      final (a, b) = pair(letters);
      b.toFront('a');
      sync(a, b);
      a.toBack('a');
      sync(a, b);
      expect(b.undo(), isFalse);
      expect(ids(b), 'abcde');
      expect(b.order.length, 5);
    });
    test('undo skips a replaced step and takes the one before it', () {
      final (a, b) = pair(letters);
      a.toFront('a');
      sync(a, b);
      b.toBack('a');
      sync(a, b);
      a.undo();
      // Not the move: that is B's now. So the step before, creating e.
      expect(ids(a), 'abcd');
    });
  });

  group('E text', () {
    test(
      'two people type in one note: letters merge, none doubled',
      () => race(
        note,
        (a) {
          for (final (i, c) in 'ALPHA'.split('').indexed) {
            a.type('n', 5 + i, c);
          }
        },
        (b) {
          for (final (i, c) in ['b', '🙂', 'c'].indexed) {
            b.type('n', [5, 6, 8][i], c);
          }
        },
        (m) => expect(only(m).text, anyOf('helloALPHAb🙂c', 'hellob🙂cALPHA')),
      ),
    );
    test('undo one letter', () {
      final (a, b) = pair(note);
      a.type('n', 5, '1');
      b.type('n', 5, '2');
      sync(a, b);
      a.undo();
      sync(a, b);
      expect(only(b).text, 'hello2');
    });
    test('text is on the board, not ephemeral', () {
      final a = Board(1);
      note(a);
      a.type('n', 5, '!');
      expect(only(Board(2)..apply(a.updates())).text, 'hello!');
    });
    test('both erase the same letters and both undo: they come back twice', () {
      // Known gap: each undo types the letters again. Nothing is lost.
      final (a, b) = pair(note);
      a.erase('n', 0, 2);
      b.erase('n', 0, 2);
      sync(a, b);
      a.undo();
      sync(a, b);
      expect(only(b).text, 'hello');
      b.undo();
      sync(a, b);
      expect(only(a).text, 'hehello');
    });
  });

  group('F schema', () {
    final v2 = {...v1Types, 'poll'};
    test('unknown type: kept, shown as a box, movable', () {
      final n = Board(1, types: v2), old = Board(2);
      n.create('poll', {
        'votes': {'yes': 3},
        'pos': [4, 4],
      }, id: 'p');
      sync(n, old, sameTypes: false);
      expect(only(old).known, isFalse);
      old.set(
        ['p'],
        {
          'pos': [8, 8],
        },
      );
      sync(n, old, sameTypes: false);
      expect(only(n).known, isTrue);
      expect(only(n).pos, [8, 8]);
      expect(only(n).fields['votes'], {'yes': 3});
    });
    test('unknown field: kept through edits by an old app', () {
      final (n, old) = pair(
        (a) => a.create('rect', {'author': 'Ann'}, id: 'r'),
      );
      old
        ..set(['r'], {'color': 5})
        ..delete('r')
        ..undo();
      sync(n, old);
      expect(only(n).author, 'Ann');
    });
    test('missing field: a new app reads null and shows "unknown author"', () {
      final (_, n) = pair((old) => old.create('rect', {}, id: 'r'));
      expect(only(n).optional<String>('author'), isNull);
      expect(only(n).author, 'unknown author');
    });
    test('image: the schema holds a hash, not bytes', () {
      final a = Board(1)
        ..create('image', {
          'asset': 'ab' * 32,
          'pixels': [640, 480],
        });
      expect(only(a).known, isTrue);
      expect(a.updates().length, lessThan(1000));
    });
  });

  group('H hostile values', () {
    final bad = <String, void Function(Board)>{
      'element is a number': (b) => b.elements['x'] = 5,
      'element is a plain map': (b) =>
          b.elements['x'] = {'type': 'sticky', 'pos': 1},
      'no type': (b) => b.create('rect', {'type': null}, id: 'x'),
      'type is a list': (b) => b.create('rect', {
        'type': [1],
      }, id: 'x'),
      'position is text': (b) => b.create('rect', {'pos': 'here'}, id: 'x'),
      'position has three numbers': (b) => b.create('rect', {
        'pos': [1, 2, 3],
      }, id: 'x'),
      'position is not finite': (b) => b.create('rect', {
        'pos': [double.nan, 0],
      }, id: 'x'),
      'position is infinite': (b) => b.create('rect', {
        'size': [double.infinity, 0],
      }, id: 'x'),
      'position is huge': (b) => b.create('rect', {
        'pos': [1e300, 0],
      }, id: 'x'),
      'points cut short': (b) =>
          b.create('stroke', {'points': Uint8List(7)}, id: 'x'),
      'points missing': (b) => b.create('stroke', {}, id: 'x'),
      'points not finite': (b) => b.create('stroke', {
        'points': pack([double.nan, 1]),
      }, id: 'x'),
    };
    bad.forEach(
      (name, attack) => test('$name: skipped, the rest is drawn', () {
        final (a, evil) = pair(letters);
        attack(evil);
        evil.doc.commit();
        sync(a, evil);
        expect(ids(a), 'abcde');
        expect(() => jsonEncode(a.exportJson()), returnsNormally);
      }),
    );
    test('text replaced by a number: drawn empty', () {
      final (a, evil) = pair(note);
      evil.set(['n'], {'text': 7});
      sync(a, evil);
      expect(only(a).text, '');
    });
    test('too many points or letters: cut', () {
      final a = Board(1)
        ..create('stroke', {'points': Uint8List(8 * 6000)})
        ..create('text', {}, text: 'x' * 20000);
      expect(a.visible()[0].points!.length, maxPoints * 2);
      expect(a.visible()[1].text!.length, maxText);
    });
    test('order holds repeats, unknown ids and junk; or is emptied', () {
      final (a, evil) = pair(letters);
      evil.order
        ..insert(0, 'e')
        ..insert(0, 'ghost')
        ..insert(0, {'q': 1});
      evil.doc.commit();
      sync(a, evil);
      expect(ids(a), 'eabcd');
      evil.order.clear();
      evil.doc.commit();
      sync(a, evil);
      expect(ids(a), 'abcde');
    });
    test('a repeated id can still be moved', () {
      final (a, evil) = pair(letters);
      evil.order.push('a');
      evil.doc.commit();
      sync(a, evil);
      a.toFront('b');
      expect(ids(a), 'acdeb');
      a.toFront('a');
      expect(ids(a), anyOf('cdeba', 'cdeab'));
    });
  });

  test('I both delete the same element: nothing else breaks', () {
    final (a, b) = pair(letters);
    a.set(['a'], {'color': 1});
    a.delete('b');
    b.delete('b');
    sync(a, b);
    a.undo();
    b.undo();
    sync(a, b);
    print(
      'both deleted, both undid: ${ids(a) == 'abcde' ? 'back' : 'still hidden (documented)'}',
    );
    expect(find(a, 'c'), isNotNull);
    expect(ids(a).replaceAll('b', ''), 'acde');
    a.set(['b'], {'deleted': false});
    sync(a, b);
    expect(ids(b), 'abcde');
  });

  test('export to JSON and rebuild', () {
    final a = Board(1);
    letters(a);
    a
      ..set(
        ['b'],
        {
          'color': 3,
          'later': {
            'x': [1, true, null],
          },
        },
      )
      ..type('b', 0, 'héllo 🙂')
      ..toFront('a')
      ..delete('d');
    a.raw('c')['pressure'] = Uint8List.fromList([1, 200]);
    a.doc.commit();
    final json = jsonEncode(a.exportJson());
    final b = Board(2)..importJson(jsonDecode(json) as Map<String, Object?>);
    expect(jsonEncode(b.exportJson()), json);
    expect(ids(b), 'bcea');
    expect(find(b, 'c')!.points, [0, 0, 1, 1]);
  });

  test('H history only grows, also when elements are deleted', () {
    final a = Board(1);
    note(a);
    var last = 0;
    for (var i = 0; i < 20; i++) {
      for (var k = 0; k < 50; k++) {
        a.set(
          ['n'],
          {
            'pos': [i, k],
          },
        );
      }
      if (i == 10) a.delete('n');
      final size = a.updates().length;
      expect(size, greaterThan(last));
      last = size;
    }
    print(
      'one note moved 1,000 times: $last bytes of updates, '
      '${a.doc.exportSnapshot().length} as a snapshot, '
      '${a.doc.export(ExportMode.stateOnly()).length} without history',
    );
  });
}
