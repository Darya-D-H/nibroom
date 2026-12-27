import 'package:demo_spike/lan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final id = 'A' * 22;
  final good = {'v': '1', 'b': id, 's': id, 't': 'Plan', 'h': 'Ana', 'n': '1'};

  test('a good record gives one address per private IPv4 address', () {
    final f = parseRecord(good, ['192.168.1.7', 'fe80::1', '8.8.8.8', '172.20.0.1'], 47800)!;
    expect(f.uris.map((u) => '$u'), ['ws://192.168.1.7:47800', 'ws://172.20.0.1:47800']);
  });

  test("the host's own addresses come second, without repeats", () {
    final f = parseRecord(
      {...good, 'a': '192.168.1.7,192.168.32.1,evil.example,8.8.8.8,192.168.1.7/x'},
      ['192.168.32.1'],
      47800,
    )!;
    expect(f.uris.map((u) => u.host), ['192.168.32.1', '192.168.1.7']);
  });

  test('records that do not fit are ignored', () {
    for (final (k, v) in [
      ('v', '2'),
      ('b', 'x'),
      ('s', '$id!'),
      ('t', 'x' * 65),
      ('h', 'é' * 17),
    ]) {
      expect(parseRecord({...good, k: v}, const [], 47800), isNull, reason: k);
      expect(parseRecord({...good}..remove(k), const [], 47800), isNull, reason: 'no $k');
    }
    expect(parseRecord(good, const [], 0), isNull);
  });

  test('text loses control and direction characters', () {
    expect(parseRecord({...good, 't': 'a\u202eb\nc'}, const [], 1)!.title, 'abc');
  });
}
