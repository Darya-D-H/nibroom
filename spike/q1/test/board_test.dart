import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:q1_spike/board.dart';
import 'package:q1_spike/guard.dart';
import 'package:test/test.dart';

/// yjs_dart failed crash test C, so by default only dart_crdt runs here.
final name = Platform.environment['CRDT'] ?? 'dart_crdt';

void main() {
  void t(String title, String Function(Make) body) => test(title, () async {
        final make = libraries[name]!;
        final r = await guarded(() => body(make), limit: const Duration(seconds: 25));
        if (r.isNotEmpty) print('$title: $r');
      });

  group(name, () {
    t('1 basic operations', basic);
    t('2 convergence, 200 seeds', (m) => converge(m));
    t('2 convergence with undo and redo, 200 seeds', (m) => converge(m, undo: true));
    t('5 whiteboard, two peers at once', whiteboard);
    t('6 undo and redo only touch the user\'s own edits', undo);
    t('6 undo and redo, one kind of edit at a time', undoKinds);
    t('6 undo brings back a deleted sticky note', undoDelete);
    t('6 undo after someone else deleted the element', undoGone);
    t('7 awareness', awareness);
    t('an update that adds nothing is not announced', quiet);
    test('8 official Yjs, both directions', interop);
  });
}

Board standard(Make make, int client) {
  final b = make(client);
  for (var i = 0; i < 10; i++) {
    b.put('s$i', {'type': 'stroke', 'color': 0xff0000, 'points': [for (var p = 0; p < 40; p++) p * 1.5]});
  }
  for (var i = 0; i < 3; i++) {
    b.put('n$i', {'type': 'sticky', 'x': 1.5, 'y': i}, text: 'note $i');
  }
  b.put('i0', {'type': 'image', 'x': 0, 'y': 0, 'assetHash': 'ab' * 32});
  b.elements().keys.toList().indexed.forEach((e) => b.order(e.$1, e.$2));
  return b;
}

void sync(Board a, Board b) {
  final toB = a.diff(b.sv()), toA = b.diff(a.sv());
  b.apply(toB);
  a.apply(toA);
}

String basic(Make make) {
  final a = make(1), full = make(2), step = make(3), v = make(4);
  a.onUpdate(step.apply);
  a.put('s', {'type': 'stroke', 'points': [1, 2.5, -3], 'on': true, 'none': null});
  a.putNestedPoints('p', [1, 2, 3]);
  a.put('n', {'type': 'sticky'}, text: 'héllo 🙂 wörld');
  v.apply(a.diff());
  a.type('n', 8, '!');
  equal(a.text('n'), 'héllo 🙂! wörld');
  a.erase('n', 5, 3);
  equal(a.text('n'), 'héllo! wörld');
  a..order(0, 's')..order(1, 'n')..order(1, 'p');
  a.remove('p');
  full.apply(a.diff());
  v.apply(a.diff(v.sv()));
  equal(a.json(), '{"elements":{"n":{"text":"héllo! wörld","type":"sticky"},'
      '"s":{"none":null,"on":true,"points":[1,2.5,-3],"type":"stroke"}},"order":["s","p","n"]}');
  for (final b in [full, step, v]) {
    equal(b.json(), a.json());
  }
  return '';
}

/// Random edits on three boards. Returns every local update and the final board.
(List<Uint8List>, Board) session(Make make, int seed, {bool undo = false}) {
  final r = Random(seed);
  final bs = [make(1), make(2), make(3)];
  final ups = <Uint8List>[];
  var remote = false;
  for (final b in bs) {
    if (undo) b.startUndo();
    b.onUpdate((u) {
      if (!remote) ups.add(u);
    });
  }
  void deliver(Board from, Board to) {
    remote = true;
    to.apply(from.diff(to.sv()));
    remote = false;
  }

  for (var i = 0; i < 60; i++) {
    final b = bs[r.nextInt(3)];
    final e = b.elements();
    final notes = [for (final k in e.keys) if ((e[k] as Map)['text'] != null) k]..sort();
    final k = r.nextInt(undo ? 11 : 9);
    if (k < 2 || notes.isEmpty) {
      final id = '${b.client}-$i';
      b.put(id, {'type': 'sticky', 'points': [i, 1.5]}, text: 'hi 🙂');
      b.order(r.nextInt(b.orderList().length + 1), id);
    } else if (k < 5) {
      final id = notes[r.nextInt(notes.length)];
      b.type(id, r.nextBool() ? 0 : b.text(id).length, '${'xyz'[r.nextInt(3)]}🎈');
    } else if (k < 6) {
      final id = notes[r.nextInt(notes.length)];
      if (b.text(id).startsWith('hi')) b.erase(id, 0, 2);
    } else if (k < 7) {
      b.remove(notes[r.nextInt(notes.length)]);
    } else if (k < 9) {
      final to = bs[r.nextInt(3)];
      if (to != b) deliver(b, to);
    } else {
      k == 9 ? b.undo() : b.redo();
    }
  }
  for (var pass = 0; pass < 2; pass++) {
    for (final a in bs) {
      for (final b in bs) {
        if (a != b) deliver(a, b);
      }
    }
  }
  equal(bs[1].json(), bs[0].json(), 'seed $seed, 1 and 2');
  equal(bs[2].json(), bs[0].json(), 'seed $seed, 1 and 3');
  return (ups, bs[0]);
}

String converge(Make make, {bool undo = false}) {
  final failed = <int>[];
  String? first;
  final drop = Platform.environment['BREAK'] == 'drop';
  for (var seed = 0; seed < 200; seed++) {
    try {
      final (ups, end) = session(make, seed, undo: undo);
      final r = Random(seed);
      final late = make(9);
      if (drop) ups.removeAt(ups.length ~/ 2);
      final mixed = [...ups, for (final u in ups) if (r.nextInt(4) == 0) u]..shuffle(r);
      mixed.forEach(late.apply);
      equal(late.json(), end.json(), 'seed $seed, updates in random order');
    } catch (e) {
      failed.add(seed);
      first ??= '$e';
    }
  }
  check(failed.isEmpty, '${failed.length} of 200 seeds differ. First: $first');
  return '200 seeds equal';
}

String whiteboard(Make make) {
  final a = standard(make, 1), b = make(2)..apply(a.diff());
  equal(b.json(), a.json());
  for (var i = 0; i < 5; i++) {
    a..put('a$i', {'type': 'stroke', 'points': [i]})..order(0, 'a$i');
    b..put('b$i', {'type': 'stroke', 'points': [i]})..order(0, 'b$i');
  }
  for (final (i, c) in 'ALPHA'.split('').indexed) {
    a.type('n1', 4 + i, c);
  }
  for (final (i, c) in ['B', 'e', 't', '🙂', 'a'].indexed) {
    b.type('n1', 4 + ['', 'B', 'Be', 'Bet', 'Bet🙂'][i].length, c);
  }
  sync(a, b);
  equal(b.json(), a.json());
  final s = a.text('n1');
  check(s == 'noteALPHABet🙂a 1' || s == 'noteBet🙂aALPHA 1', 'typed text was mixed or lost: $s');
  equal(a.elements().length, 24);
  equal(a.orderList().toSet().length, 24);
  return '';
}

String undo(Make make) {
  final a = make(1)..put('n', {'type': 'sticky'}, text: 'base');
  final b = make(2)..apply(a.diff());
  for (final x in [a, b]) {
    x.startUndo(trackRemote: Platform.environment['BREAK'] == 'origin');
  }
  a.type('n', 4, ' A');
  a.put('sa', {'type': 'stroke'});
  sync(a, b);
  b.type('n', 0, 'B ');
  b.put('sb', {'type': 'stroke'});
  sync(a, b);
  check(a.undo(), 'nothing to undo');
  sync(a, b);
  check(!b.elements().containsKey('sa') && b.elements().containsKey('sb'), 'stroke undo: ${b.json()}');
  a.undo();
  sync(a, b);
  equal(b.text('n'), 'B base');
  check(!a.undo(), 'A can undo something that is not theirs: ${a.json()}');
  a..redo()..redo();
  sync(a, b);
  equal(b.text('n'), 'B base A');
  check(b.elements().containsKey('sa'), 'redo lost the stroke');
  equal(a.json(), b.json());
  return '';
}

/// Every kind of edit a board makes, undone and redone on its own.
String undoKinds(Make make) {
  final edits = <String, void Function(Board)>{
    'type': (b) => b.type('n', 4, 'X'),
    'erase': (b) => b.erase('n', 0, 2),
    'add an element': (b) => b.put('new', {'type': 'stroke'}),
    'move an element': (b) => b.set('n', 'x', 9),
    'delete an element': (b) => b.remove('n'),
    'add to order': (b) => b.order(0, 'n'),
  };
  final wrong = <String>[];
  for (final MapEntry(key: what, value: edit) in edits.entries) {
    final b = make(1)..put('n', {'type': 'sticky', 'x': 5}, text: 'base');
    b.startUndo();
    final before = b.json();
    edit(b);
    final after = b.json();
    b.undo();
    if (b.json() != before) wrong.add('undo "$what" gives ${b.json()}');
    b.redo();
    if (b.json() != after) wrong.add('redo "$what" gives ${b.json()}');
  }
  check(wrong.isEmpty, 'started from n = {text: base, type: sticky, x: 5}\n  ${wrong.join('\n  ')}');
  return '';
}

String undoDelete(Make make) {
  final a = make(1)..put('n', {'type': 'sticky', 'x': 5}, text: 'keep me');
  a.startUndo();
  final b = make(2)..apply(a.diff());
  final before = a.json();
  a.remove('n');
  sync(a, b);
  a.undo();
  sync(a, b);
  equal(a.json(), before);
  equal(b.json(), before);
  a.type('n', 0, 'X');
  b.type('n', 7, 'Y');
  sync(a, b);
  equal(b.text('n'), 'Xkeep meY');
  return '';
}

String undoGone(Make make) {
  final a = make(1)..put('n', {'type': 'sticky'}, text: 'x');
  a.startUndo();
  final b = make(2)..apply(a.diff());
  a.type('n', 1, 'mine');
  sync(a, b);
  b.remove('n');
  sync(a, b);
  a.undo();
  sync(a, b);
  equal(a.json(), b.json());
  return 'after undo: ${a.json()}';
}

String awareness(Make make) {
  final a = make(1), b = make(2);
  final before = b.json();
  final state = {'name': 'Ada', 'cursor': [1.5, 2], 'stroke': [for (var i = 0; i < 100; i++) i]};
  b.presence({'name': 'Bo'});
  b.applyPresence(a.presence(state));
  equal(jsonEncode(b.presences()[1]), jsonEncode(state));
  b.applyPresence(a.presence({'name': 'Ada'}));
  equal(jsonEncode(b.presences()[1]), '{"name":"Ada"}');
  b.applyPresence(a.presence(null));
  check(b.presences()[1] == null, 'A is still shown after leaving');
  equal(b.json(), before);
  a.close();
  b.close();
  return '';
}

String quiet(Make make) {
  final a = make(1), b = make(2);
  var n = 0;
  b.onUpdate((_) => n++);
  a.put('n', {'type': 'sticky'}, text: 'x');
  final u = a.diff();
  b.apply(u);
  equal(n, 1);
  b.apply(u);
  a.remove('n');
  final d = a.diff();
  b..apply(d)..apply(d);
  equal(n, 2);
  return '';
}

Future<void> interop() async {
  final make = libraries[name]!;
  final dir = Directory('build')..createSync();
  File('build/dart.json').writeAsStringSync(await guarded(() => jsonEncode([
        for (var s = 0; s < 200; s++)
          if (session(make, s) case (final ups, final end))
            {'seed': s, 'json': end.json(), 'updates': [...ups.map(base64Encode)]..shuffle(Random(s))}
      ]), limit: const Duration(seconds: 25)));
  final node = await Process.run('node', ['js/interop.mjs', dir.path]);
  print('${node.stdout}${node.stderr}'.trim());
  final js = File('build/js.json').readAsStringSync();
  print(await guarded(() {
    var bad = 0;
    String? first;
    for (final s in jsonDecode(js) as List) {
      try {
        final b = make(99);
        for (final u in s['updates'] as List) {
          b.apply(base64Decode(u as String));
        }
        equal(b.json(), s['json'], 'seed ${s['seed']}');
      } catch (e) {
        bad++;
        first ??= '$e';
      }
    }
    check(bad == 0, '$bad of 200 Yjs sessions differ in Dart. First: $first');
    return 'Dart replayed 200 Yjs sessions, 0 differ';
  }, limit: const Duration(seconds: 25)));
  expect(node.exitCode, 0);
}
