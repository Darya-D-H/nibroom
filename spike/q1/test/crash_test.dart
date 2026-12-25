import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:q1_spike/board.dart';
import 'package:q1_spike/guard.dart';
import 'package:test/test.dart';

const stroke = {'type': 'stroke', 'points': [1, 2, 3, 4]};

void main() {
  final only = Platform.environment['CRDT'];
  for (final name in only == null ? libraries.keys : [only]) {
    void t(String title, String Function(Make) body) =>
        test(title, () async {
          final r = await guarded(name, body);
          if (r.isNotEmpty) print('$name $title: $r');
        });

    group(name, () {
      t('3a root text never registered, then asked for', rootText);
      t('A1 crafted update with an unknown root', craftedRoot);
      t('A2 crafted update with the wrong kind of content in our roots', wrongKind);
      t('A3 damaged updates', damaged);
      t('A4 crafted update holding a sub-document', subDocument);
      t('B nested text, element unknown to the receiver', nested);
      t('C1 updates arrive before the ones they need', pending);
      t('C2 receiver has not created the roots yet', rootsLate);
    });
  }
}

String rootText(Make make) {
  final a = make(1), b = make(2);
  a.rootInsert('text', 'note', 'hello');
  b.apply(a.diff());
  equal(b.rootText('note'), 'hello');
  return '';
}

/// The receiver must still work after the attack, and be able to pass it on.
void stillWorks(Make make, Board b) {
  final honest = make(3)..put('s1', stroke)..order(0, 's1');
  b.apply(honest.diff());
  b.put('n1', {'type': 'sticky'}, text: 'hi');
  check(b.elements().containsKey('s1') && b.text('n1') == 'hi', 'board damaged: ${b.json()}');
  final late = make(4)..apply(b.diff());
  equal(late.json(), b.json(), 'a later peer differs');
}

String craftedRoot(Make make) {
  for (final kind in ['text', 'array']) {
    final evil = make(666)..rootInsert(kind, 'evil', 'x');
    final b = make(2)..apply(evil.diff());
    stillWorks(make, b);
  }
  return '';
}

String wrongKind(Make make) {
  for (final (kind, name) in [('text', 'elements'), ('array', 'elements'), ('text', 'order')]) {
    final evil = make(666, roots: false)..rootInsert(kind, name, 'x');
    final b = make(2)..apply(evil.diff());
    b.json();
    stillWorks(make, b);
  }
  return '';
}

/// elements.set('e', a sub-document), as official Yjs writes it and as yjs_dart reads it.
/// Rejecting it is fine; the board must still work.
String subDocument(Make make) {
  for (final update in ['AQGaBQApAQhlbGVtZW50cwFlBGV2aWx2AAA=', 'AQGaBQApAQhlbGVtZW50cwFldwRldmlsAA==']) {
    final b = make(2);
    try {
      b.apply(base64Decode(update));
    } catch (_) {}
    stillWorks(make, b);
  }
  return '';
}

/// Loro checks a checksum first. An attacker can recompute it, so the test does too.
void reseal(Uint8List u) {
  if (u.length < 22 || ascii.decode(u.sublist(0, 4), allowInvalid: true) != 'loro') return;
  ByteData.sublistView(u).setUint32(16, xxh32(Uint8List.sublistView(u, 20), 0x4f524f4c), Endian.little);
}

int xxh32(Uint8List b, int seed) {
  const p1 = 2654435761, p2 = 2246822519, p3 = 3266489917, p4 = 668265263, p5 = 374761393;
  int u(int x) => x & 0xffffffff;
  int rotl(int x, int n) => u(x << n) | (x >> (32 - n));
  final d = ByteData.sublistView(b);
  var i = 0, h = u(seed + p5);
  if (b.length >= 16) {
    final v = [u(seed + p1 + p2), u(seed + p2), seed, u(seed - p1)];
    for (; i + 16 <= b.length; i += 16) {
      for (var k = 0; k < 4; k++) {
        v[k] = u(rotl(u(v[k] + d.getUint32(i + 4 * k, Endian.little) * p2), 13) * p1);
      }
    }
    h = u(rotl(v[0], 1) + rotl(v[1], 7) + rotl(v[2], 12) + rotl(v[3], 18));
  }
  h = u(h + b.length);
  for (; i + 4 <= b.length; i += 4) {
    h = u(rotl(u(h + d.getUint32(i, Endian.little) * p3), 17) * p4);
  }
  for (; i < b.length; i++) {
    h = u(rotl(u(h + b[i] * p5), 11) * p1);
  }
  h = u((h ^ (h >> 15)) * p2);
  h = u((h ^ (h >> 13)) * p3);
  return h ^ (h >> 16);
}

String damaged(Make make) {
  final evil = make(666)..put('e1', stroke)..put('e2', {'type': 'sticky'}, text: 'abc');
  final good = evil.diff();
  final sealed = Uint8List.fromList(good);
  reseal(sealed);
  equal(sealed, good, 'reseal computes a wrong checksum');
  final r = Random(1);
  var rejected = 0, broken = 0;
  final kinds = <String, int>{};
  for (var i = 0; i < 2000; i++) {
    final bad = Uint8List.fromList(good);
    for (var n = 1 + r.nextInt(3); n > 0; n--) {
      bad[r.nextInt(bad.length)] = r.nextInt(256);
    }
    reseal(bad);
    final b = make(2);
    try {
      b.apply(bad);
    } catch (_) {
      rejected++;
    }
    try {
      stillWorks(make, b);
    } catch (e) {
      broken++;
      final k = '${e.runtimeType} ${'$e'.split('\n').first}';
      kinds.update(k.length > 90 ? k.substring(0, 90) : k, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  check(broken == 0, '$rejected of 2000 rejected; board unusable afterwards in $broken: $kinds');
  return '$rejected of 2000 rejected, none broke the board';
}

String nested(Make make) {
  final a = make(1), b = make(2);
  a.put('s1', stroke);
  b.apply(a.diff());
  b.apply(a.edit(() => a.put('n1', {'type': 'sticky'}, text: 'hello')));
  equal(b.text('n1'), 'hello');
  a.apply(b.edit(() => b.type('n1', 5, ' there')));
  equal(a.text('n1'), 'hello there');
  equal(a.json(), b.json());
  return '';
}

String pending(Make make) {
  final a = make(1);
  final u = [
    a.edit(() => a.put('n1', {'type': 'sticky'}, text: 'a')),
    a.edit(() => a.type('n1', 1, 'b')),
    a.edit(() => a.type('n1', 2, 'c')),
    a.edit(() => a.erase('n1', 0, 1)),
    a.edit(() => a.put('s1', stroke)),
    a.edit(() => a.remove('s1')),
    for (var i = 0; i < 40; i++) a.edit(() => a.type('n1', 1, '$i')),
  ];
  // 2, 3, 1; then everything backwards; then 20 random orders.
  final some = make(2)..apply(u[1])..apply(u[2])..apply(u[0]);
  equal(some.text('n1'), 'abc');
  final r = Random(7);
  for (final order in [u.reversed.toList(), for (var i = 0; i < 20; i++) [...u]..shuffle(r)]) {
    final b = make(2);
    order.forEach(b.apply);
    equal(b.json(), a.json());
  }
  return '';
}

String rootsLate(Make make) {
  final a = make(1)..put('n1', {'type': 'sticky'}, text: 'hi')..order(0, 'n1');
  final b = make(2, roots: false)..apply(a.diff());
  b.registerRoots();
  equal(b.json(), a.json());
  return '';
}
