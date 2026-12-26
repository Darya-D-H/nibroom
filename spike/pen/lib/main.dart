import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show FramePhase, PictureRecorder, PlatformDispatcher;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:stylet/stylet.dart';

import 'fake_pen.dart';
import 'pen_input.dart';
import 'stroke.dart';

const title = 'pen_spike';

/// The board: finished strokes, and the pen stroke in progress.
class Ink extends ChangeNotifier {
  final done = <List<Sample>>[];
  PenStroke? current;
  bool erasing = false;

  /// Frame number and time of the first frame that drew the current stroke.
  int? firstFrame, firstPaint;

  /// Arrival times on the Dart side.
  int? nativeDown, flutterDown;

  /// Total number of points when each frame was drawn.
  final paints = <({int frame, int points})>[];

  /// Everything that arrived, for the tests.
  final native = <StylusMotionEvent>[], flutter = <PointerEvent>[];
  int nativePredictions = 0, wrongPair = 0;
  var watch = NativeWatch();

  void changed() => notifyListeners();

  void begin() {
    current ??= PenStroke();
  }

  void onNative(StylusMotionEvent e) {
    native.add(e);
    watch.native();
    if (!e.isDown || e.tool == StylusTool.unknown) return;
    nativeDown ??= Timeline.now;
    begin();
    current!.addNative((x: e.position.dx, y: e.position.dy, pressure: e.normalizedPressure ?? 0.5));
    changed();
  }

  void onFlutter(PointerEvent e) {
    if (e.kind != PointerDeviceKind.stylus && e.kind != PointerDeviceKind.invertedStylus) return;
    flutter.add(e);
    watch.flutter();
    if (e is PointerDownEvent || e is PointerMoveEvent) {
      flutterDown ??= Timeline.now;
      // What StyletListener would have given us for this event.
      final paired = Stylet.instance.convertPointerEvent(event: e).normalizedPressure ?? 0;
      if ((paired - e.pressure / e.pressureMax).abs() > 1e-6) wrongPair++;
      begin();
      current!.addFlutter((
        x: e.localPosition.dx,
        y: e.localPosition.dy,
        pressure: (e.pressure / e.pressureMax).clamp(0, 1),
      ));
      changed();
    }
  }

  void clear() {
    current?.builder.dispose();
    current = null;
    firstFrame = firstPaint = nativeDown = flutterDown = null;
    paints.clear();
    wrongPair = 0;
    watch = NativeWatch();
    native.clear();
    flutter.clear();
    changed();
  }
}

final finished = InkImage();

class DonePainter extends CustomPainter {
  DonePainter(this.strokes);
  final List<List<Sample>> strokes;
  void _all(Canvas canvas) {
    for (final s in strokes) {
      drawInk(canvas, s, 0, s.length - 1);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!bakeInk || strokes.isEmpty) return _all(canvas);
    finished
      ..dispose()
      ..add(size, scale, _all)
      ..paint(canvas, scale);
  }

  @override
  bool shouldRepaint(DonePainter old) => false;
}

class CurrentPainter extends CustomPainter {
  CurrentPainter(this.ink) : super(repaint: ink);
  final Ink ink;
  @override
  void paint(Canvas canvas, Size size) {
    final builder = ink.current?.builder;
    if (builder == null || builder.points.isEmpty) return;
    final frame = PlatformDispatcher.instance.frameData.frameNumber;
    ink.firstFrame ??= frame;
    ink.firstPaint ??= Timeline.now;
    ink.paints.add((frame: frame, points: builder.points.length));
    builder.paint(canvas, size, scale);
  }

  @override
  bool shouldRepaint(CurrentPainter old) => true;
}

final ink = Ink();
final frames = <int, FrameTiming>{};
double scale = 1;

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  SchedulerBinding.instance.addTimingsCallback((list) {
    for (final f in list) {
      frames[f.frameNumber] = f;
    }
  });
  Stylet.instance.nativeMotions.listen(ink.onNative);
  Stylet.instance.predictions.listen((_) => ink.nativePredictions++);
  final [mode, out] = args;
  bakeInk = !mode.endsWith('-unbaked');
  if (mode.startsWith('full')) ink.done.addAll(_finished(500));
  scale = PlatformDispatcher.instance.views.first.devicePixelRatio;
  runApp(
    ColoredBox(
      color: const Color(0xFFFFFFFF),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: ink.onFlutter,
        onPointerMove: ink.onFlutter,
        onPointerUp: ink.onFlutter,
        onPointerHover: ink.onFlutter,
        child: Stack(
          textDirection: TextDirection.ltr,
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: CustomPaint(painter: DonePainter(ink.done), isComplex: true)),
            RepaintBoundary(child: CustomPaint(painter: CurrentPainter(ink))),
          ],
        ),
      ),
    ),
  );
  Timer(const Duration(seconds: 2), () async {
    Object result;
    try {
      final window = prepareWindow(title, 1000, 760);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      result = await switch (mode) {
        'latency' || 'full' || 'full-unbaked' => _latency(window),
        'points' => _points(window, busy: false),
        'busy' => _points(window, busy: true),
        'long' || 'long-unbaked' => _long(window),
        _ => _kinds(window),
      };
    } catch (e, s) {
      result = {'error': '$e', 'stack': '$s'};
    }
    File(out).writeAsStringSync(jsonEncode(result));
    exit(0);
  });
}

/// Finished strokes along the edges, away from where the pen is tested.
List<List<Sample>> _finished(int count) {
  final random = Random(2);
  return List.generate(count, (i) {
    final x = random.nextDouble() * 900, y = 500 + random.nextDouble() * 180;
    return List.generate(
      60,
      (j) => (
        x: x + j * 1.5 + 8 * sin(j / 5),
        y: y + 12 * cos(j / 7 + i),
        pressure: 0.3 + 0.5 * sin(j / 60 * pi),
      ),
    );
  });
}

/// 200 short strokes, each on clean paper: pen-down until the ink is drawn and on the screen.
Future<Object> _latency(int window) async {
  final rows = <Map<String, Object?>>[], moves = <double>[];
  // Flutter reports frame times in batches, so the rows are filled in at the end.
  final later = <void Function()>[];
  final capabilities = [for (final f in (await Stylet.instance.capabilities).features) f.name];
  for (var i = 0; i < 200; i++) {
    ink.clear();
    await SchedulerBinding.instance.endOfFrame;
    final x = 60 + (i % 20) * 40, y = 60 + (i ~/ 20) * 30;
    final [times] = await play(window, [
      [
        Step(x, y),
        for (var j = 1; j < 24; j++) Step(x + j, y + j ~/ 2),
        Step(x + 24, y + 12, touching: false),
      ],
    ], watch: true);
    final stroke = ink.current, frame = ink.firstFrame;
    final paints = [...ink.paints], first = ink.firstPaint;
    final native = ink.nativeDown, flutter = ink.flutterDown;
    final points = stroke?.builder.points.length;
    later.add(() {
      final timing = frames[frame];
      final t0 = times.injected.first;
      rows.add({
        'native': native == null ? null : native - t0,
        'flutter': flutter == null ? null : flutter - t0,
        'vsync': _at(timing, FramePhase.vsyncStart, t0),
        'build': _at(timing, FramePhase.buildStart, t0),
        'paint': first == null ? null : first - t0,
        'built': _at(timing, FramePhase.buildFinish, t0),
        'raster': _at(timing, FramePhase.rasterFinish, t0),
        'screen': times.onScreen == null ? null : times.onScreen! - t0,
        'polls': times.polls,
        'points': points,
      });
      // While drawing: point number n was injected at injected[n], and is in the first frame with more than n points.
      if (points == 24) {
        for (var n = 1; n < 24; n++) {
          final shown = paints.where((p) => p.points > n).firstOrNull;
          final done = _at(frames[shown?.frame], FramePhase.rasterFinish, times.injected[n]);
          if (done != null) moves.add(done / 1000);
        }
      }
    });
  }
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  for (final fill in later) {
    fill();
  }
  return {
    'hz': PlatformDispatcher.instance.views.first.display.refreshRate,
    'scale': scale,
    'rows': rows,
    'moves': moves,
    'capabilities': capabilities,
    'baked': await _bakedMatches(),
    'predictions': ink.nativePredictions,
  };
}

/// How many pixels differ by more than a trace between the kept image and drawing it all again.
Future<Object?> _bakedMatches() async {
  final image = finished.image;
  if (image == null) return null;
  final recorder = PictureRecorder();
  DonePainter(ink.done)._all(Canvas(recorder)..scale(scale));
  final fresh = await recorder.endRecording().toImage(image.width, image.height);
  final a = (await image.toByteData())!.buffer.asUint8List(),
      b = (await fresh.toByteData())!.buffer.asUint8List();
  var inked = 0, different = 0;
  for (var i = 3; i < a.length; i += 4) {
    if (b[i] > 128) inked++;
    if ((a[i] - b[i]).abs() > 16) different++;
  }
  return {'inked': inked, 'different': different};
}

int? _at(FrameTiming? f, FramePhase phase, int t0) =>
    f == null ? null : f.timestampInMicroseconds(phase) - t0;

/// 20 fast curves of 240 points at 240 Hz. With [busy], Dart is blocked for 45 ms at a time.
Future<Object> _points(int window, {required bool busy}) async {
  final rows = <Map<String, Object?>>[];
  Timer? blocker;
  if (busy) {
    blocker = Timer.periodic(const Duration(milliseconds: 60), (_) {
      final end = Timeline.now + 45000;
      while (Timeline.now < end) {}
    });
  }
  for (var i = 0; i < 20; i++) {
    ink.clear();
    // 240 different positions: a flower with a sharp turn about every 20 points.
    final sent = [
      for (var j = 0; j < 240; j++)
        Step(
          420 + (300 * sin(j / 20) * cos(j / 8 + i)).round(),
          340 + (250 * sin(j / 20) * sin(j / 8 + i)).round(),
          pressure: 100 + j * 3,
        ),
    ];
    await play(window, [
      [...sent, Step(sent.last.x, sent.last.y, touching: false)],
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final stroke = ink.current!;
    final real = [...stroke.builder.points];
    final simple = stroke.finish();
    var worst = 0.0;
    for (var a = 0, k = 0; k + 1 < simple.length; k++) {
      final b = real.indexOf(simple[k + 1], a + 1);
      for (var n = a + 1; n < b; n++) {
        worst = max(worst, deviation(real[n], real[a], real[b]));
      }
      a = b;
    }
    // The pressure numbers the points, so a match means the right point in the right order.
    final want = [for (final s in sent) s.pressure];
    List<int> numbers(Iterable<double> p) => [for (final v in p) (v * 1024).round()];
    rows.add({
      'sent': sent.length,
      'native': stroke.native,
      'flutter': stroke.flutter,
      'wrongPair': ink.wrongPair,
      'drawn': real.length,
      'exact': _same(numbers(real.map((s) => s.pressure)), want),
      'offBy': [
        if (real.length == sent.length)
          for (var n = 0; n < sent.length; n++)
            max((real[n].x * scale - sent[n].x).abs(), (real[n].y * scale - sent[n].y).abs()),
      ].fold<double>(0, max),
      'saved': simple.length,
      'savedOff': worst,
      'warnings': stroke.warnings,
    });
  }
  blocker?.cancel();
  return {'rows': rows};
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// One stroke of 10,000 points: does each frame stay cheap?
Future<Object> _long(int window) async {
  ink.clear();
  await play(window, [
    [
      for (var j = 0; j < 10000; j++)
        Step(
          450 + (400 * cos(j / 97)).round(),
          340 + (280 * sin(j / 61)).round(),
          pressure: 200 + j % 700,
          waitUs: 2000,
        ),
    ],
  ]);
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  final stroke = ink.current!;
  final late = [
    for (final p in ink.paints)
      if (p.points > 5000) frames[p.frame],
  ].nonNulls.toList();
  return {
    'points': stroke.builder.points.length,
    'frames': late.length,
    'build': [for (final f in late) f.buildDuration.inMicroseconds],
    'raster': [for (final f in late) f.rasterDuration.inMicroseconds],
  };
}

/// Different pens: does each rule for a silent fallback fire only when it should?
Future<Object> _kinds(int window) async {
  final result = <String, Object?>{};
  Future<void> test(String name, List<Step> steps) async {
    ink.clear();
    await play(window, [steps]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    ink.current?.finish();
    result[name] = {
      'native': ink.native.where((e) => e.isDown).length,
      'flutter': ink.current?.flutter ?? 0,
      'nativeHover': ink.native.where((e) => !e.isDown).length,
      'flutterHover': ink.flutter.whereType<PointerHoverEvent>().length,
      'wrongPair': ink.wrongPair,
      'warnings': ink.current?.warnings ?? const <String>[],
      'watch': ink.watch.fallenBack,
      'silent': ink.watch.longest,
      'alwaysZero': alwaysZero([for (final e in ink.flutter) (pressure: e.pressure, tilt: e.tilt)]),
      'alwaysZeroMerged': alwaysZero([
        for (final e in ink.flutter.map((e) => Stylet.instance.convertPointerEvent(event: e)))
          (pressure: e.pressure ?? 0, tilt: e.tilt ?? 0),
      ]),
      'nativeTilt': ink.native.any((e) => (e.tilt ?? 0) > 0),
      'kinds': {for (final e in ink.flutter) e.kind.name}.toList(),
      'buttons': {for (final e in ink.flutter) e.buttons}.toList(),
      'nativeButtons': {for (final e in ink.native) e.buttons}.toList(),
      'tools': {for (final e in ink.native) e.tool.name}.toList(),
    };
  }

  List<Step> line({int pressure = 512, int tilt = 20, int flags = 0, bool touching = true}) => [
    for (var i = 0; i < 40; i++)
      Step(100 + i * 5, 200, pressure: pressure, tilt: tilt, flags: flags, touching: touching),
    Step(300, 200, pressure: 0, tilt: tilt, flags: flags, touching: false),
  ];
  await test('normal', line());
  await test('slow', [
    for (var i = 0; i < 100; i++) Step(100 + i * 2, 200, pressure: 200 + i * 8),
    const Step(300, 200, touching: false),
  ]);
  await test('noTilt', line(tilt: 0));
  await test('noPressureNoTilt', line(pressure: 0, tilt: 0));
  await test('hoverOnly', line(pressure: 0, tilt: 0, touching: false));
  await test('tap', [const Step(200, 200), const Step(200, 200, touching: false)]);
  await test('eraserEnd', line(flags: penInverted | penEraser));
  await test('eraserButton', line(flags: penEraser));
  await test('invertedOnly', line(flags: penInverted));
  await test('sideButton', line(flags: penBarrel));
  return result;
}
