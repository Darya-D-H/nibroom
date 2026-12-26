@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

/// Whether Windows reports a full-screen app, game, or presentation. The answer goes in a C int.
final _state = DynamicLibrary.open('shell32.dll')
    .lookupFunction<Int32 Function(Pointer<Int32>), int Function(Pointer<Int32>)>(
      'SHQueryUserNotificationState',
    );
final _malloc = DynamicLibrary.open('msvcrt.dll')
    .lookupFunction<Pointer<Int32> Function(IntPtr), Pointer<Int32> Function(int)>('malloc');

void refuseFullScreen() {
  final state = _malloc(4);
  if (_state(state) != 0) fail('cannot tell whether a full-screen app is open');
  if (const [2, 3, 4].contains(state.value)) fail('a full-screen app is open, so the pen tests must not run');
}

/// Runs the real app in its own process with a simulated pen. Build it first: dart run tool/build.dart.
/// One at a time, because Windows has one pen. Don't use the mouse meanwhile.
Map<String, dynamic> run(String build, String mode) {
  refuseFullScreen();
  final out = File('build/$mode-$build.json').absolute;
  if (out.existsSync()) out.deleteSync();
  Process.runSync('build\\$build\\pen_spike.exe', [mode, out.path]);
  final result = jsonDecode(out.readAsStringSync()) as Map<String, dynamic>;
  expect(result['error'], isNull, reason: '${result['error']}');
  return result;
}

num at(Iterable<num> values, double share) {
  final v = [...values]..sort();
  return v[min(v.length - 1, (share * v.length).floor())];
}

void main() {
  for (final build in ['fixed', 'original']) {
    final works = build == 'fixed';
    test('$build Stylet: every kind of pen, and noticing a silent fallback', () {
      final kinds = run(build, 'kinds');
      for (final MapEntry(key: name, value: r) in kinds.entries) {
        final touched = name != 'hoverOnly';
        // Flutter may lose points whenever the computer is busy; the native stream may not.
        expect(r['native'], works ? greaterThanOrEqualTo(r['flutter']) : 0, reason: name);
        if (works && touched) expect(r['native'], greaterThan(0), reason: name);
        // A tap is too short for the watch; the stroke itself reports it.
        if (name != 'tap') expect(r['watch'], !works, reason: name);
        if (touched) expect(r['warnings'], works ? isEmpty : ['no native pen data'], reason: name);
        expect(
          (r['kinds'] as List).contains('invertedStylus'),
          name.startsWith('eraser') || name == 'invertedOnly',
          reason: name,
        );
        if (works)
          expect(
            (r['tools'] as List).contains('eraser'),
            (r['kinds'] as List).contains('invertedStylus'),
            reason: name,
          );
      }
      // The first rule misses the real fallback, and fires for a pen that works.
      expect(kinds['normal']['alwaysZero'], isFalse);
      expect(kinds['noPressureNoTilt']['alwaysZero'], isTrue);
      expect(kinds['hoverOnly']['alwaysZero'], isTrue);
      if (works)
        expect(kinds['slow']['wrongPair'], greaterThan(90), reason: 'StyletListener is one point behind');
    });

    for (final busy in [false, true]) {
      test('$build Stylet: fast curves${busy ? ' while Dart is busy' : ''}', () {
        for (final r in run(build, busy ? 'busy' : 'points')['rows'] as List) {
          if (works) expect(r['exact'], isTrue);
          if (busy) expect(r['flutter'], lessThan(200), reason: 'Flutter alone must lose points here');
          if (works) expect(r['offBy'], lessThan(0.01));
          expect(r['savedOff'], lessThanOrEqualTo(0.3));
          expect(r['warnings'], hasLength(works ? 0 : 1));
        }
      });
    }
  }

  test('a stroke of 10,000 points stays cheap', () {
    final r = run('fixed', 'long');
    expect(r['points'], 10000);
    expect(at((r['build'] as List).cast(), 0.99), lessThan(1000));
    expect(at((r['raster'] as List).cast(), 0.99), lessThan(4000));
  });

  for (final mode in ['latency', 'full']) {
    test('pen-down to first ink, ${mode == 'full' ? '500 strokes on the board' : 'empty board'}', () {
      final r = run('fixed', mode);
      final rows = (r['rows'] as List).cast<Map<String, dynamic>>();
      final lines = ['${r['hz']} Hz, ms, simulated pen: median / 95% / worst'];
      for (final stage in ['flutter', 'native', 'vsync', 'build', 'built', 'raster', 'screen']) {
        final v = [for (final row in rows) (row[stage] as num) / 1000];
        lines.add(
          '$stage: ${[at(v, .5), at(v, .95), v.reduce(max)].map((x) => x.toStringAsFixed(1)).join(' / ')}',
        );
      }
      final moves = (r['moves'] as List).cast<num>();
      lines.add('while drawing, to raster: ${at(moves, .5)} / ${at(moves, .95)} / ${moves.reduce(max)}');
      printOnFailure(lines.join('\n'));
      stdout.writeln(lines.join('\n'));
      final frame = 1000 / (r['hz'] as num);
      expect(rows, hasLength(200));
      expect(at([for (final row in rows) (row['screen'] as num) / 1000], .95), lessThan(3 * frame + 5));
      expect(r['predictions'], 0);
      expect(r['capabilities'], isNot(contains('predictedSamples')));
      if (mode == 'full') expect(r['baked'], containsPair('different', 0));
    });
  }
}
