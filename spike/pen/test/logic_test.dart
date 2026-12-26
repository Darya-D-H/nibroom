import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pen_spike/pen_input.dart';
import 'package:pen_spike/stroke.dart';

Sample at(double x, [double pressure = 0.5]) => (x: x, y: 0, pressure: pressure);

void main() {
  test('simplifying stays within the tolerance and keeps both ends', () {
    final random = Random(1);
    for (var run = 0; run < 200; run++) {
      var x = 0.0, y = 0.0;
      final p = [
        for (var i = 0; i < 2 + random.nextInt(300); i++)
          (
            x: x += random.nextDouble() * 4 - 1,
            y: y += random.nextDouble() * 4 - 2,
            pressure: random.nextDouble(),
          ),
      ];
      final s = simplify(p, 0.3);
      expect([s.first, s.last], [p.first, p.last]);
      for (var a = 0, k = 0; k + 1 < s.length; k++) {
        final b = p.indexOf(s[k + 1], a + 1);
        for (var n = a + 1; n < b; n++) {
          expect(deviation(p[n], p[a], p[b]), lessThanOrEqualTo(0.3));
        }
        a = b;
      }
    }
  });

  test('a change in pressure alone is kept', () {
    expect(simplify([at(0, 0), at(1, 1), at(2, 0)], 0.3), hasLength(3));
  });

  test('predicted points are replaced as a whole and never saved', () {
    final random = Random(2);
    for (var run = 0; run < 500; run++) {
      final b = StrokeBuilder(), real = <Sample>[];
      for (var i = 0; i < 100; i++) {
        if (random.nextBool()) {
          b.add(at(i.toDouble(), random.nextDouble()));
          real.add(b.points.last);
          expect(b.tail, isEmpty);
        } else {
          b.predict([for (var j = 0; j < random.nextInt(20); j++) at(1e6 + j)]);
          expect(b.tail.length, lessThanOrEqualTo(8));
        }
      }
      final saved = b.finish();
      expect(b.tail, isEmpty);
      expect(b.points, real);
      expect(real.toSet().containsAll(saved), isTrue);
    }
  });

  group('native and Flutter points', () {
    test('every native point once, and no warning, when both arrive', () {
      final s = PenStroke();
      for (var i = 0; i < 100; i++) {
        s.addNative(at(i * 2.0));
        if (i.isEven) s.addFlutter(at(i * 2.0));
      }
      s.finish();
      expect(s.builder.points.map((p) => p.x), [for (var i = 0; i < 100; i++) i * 2.0]);
      expect(s.warnings, isEmpty);
    });

    test('Flutter first, then native, gives the same stroke', () {
      final s = PenStroke();
      for (var i = 0; i < 100; i++) {
        s.addFlutter(at(i * 2.0));
        s.addNative(at(i * 2.0));
      }
      s.finish();
      expect(s.builder.points, hasLength(100));
      expect(s.warnings, isEmpty);
    });

    test('native never arrives: Flutter points are used, with a warning', () {
      final s = PenStroke();
      for (var i = 0; i < 100; i++) {
        s.addFlutter(at(i * 2.0));
      }
      s.finish();
      expect(s.builder.points, hasLength(100));
      expect(s.warnings, ['no native pen data']);
    });

    test('a tap without native data is still a dot, with a warning', () {
      final s = PenStroke()..addFlutter(at(5));
      s.finish();
      expect(s.builder.points, hasLength(1));
      expect(s.warnings, ['no native pen data']);
    });

    test('native stops in the middle: nothing lost or doubled, with a warning', () {
      final s = PenStroke();
      for (var i = 0; i < 100; i++) {
        if (i < 50) s.addNative(at(i * 2.0));
        s.addFlutter(at(i * 2.0));
      }
      s.finish();
      expect(s.builder.points.map((p) => p.x), [for (var i = 0; i < 100; i++) i * 2.0]);
      expect(s.warnings, ['native pen data stopped']);
    });
  });

  test('the watch fires while hovering, and not for a pen without pressure', () {
    final broken = NativeWatch();
    for (var i = 0; i < 10; i++) {
      broken.flutter();
    }
    expect(broken.fallenBack, isTrue);
    final fine = NativeWatch();
    for (var i = 0; i < 100; i++) {
      fine
        ..native()
        ..flutter();
    }
    expect(fine.fallenBack, isFalse);
  });

  group('pen-only mode', () {
    test('a palm before the pen is thrown away, and one after it is ignored', () {
      final p = PenOnly();
      expect(p.touchDown(1), TouchUse.draw);
      expect(p.penDown(), {1});
      expect(p.touchDown(2), TouchUse.ignore);
      p.penUp();
      expect(p.touchDown(3), TouchUse.ignore);
    });

    test('two fingers still pan after the pen was used', () {
      final p = PenOnly()
        ..penDown()
        ..penUp();
      expect(p.touchDown(1), TouchUse.ignore);
      expect(p.touchDown(2), TouchUse.pan);
    });

    test('without a pen, one finger draws', () => expect(PenOnly().touchDown(1), TouchUse.draw));
  });
}
