import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

/// One real or predicted pen position. [pressure] is 0 to 1, before the curve.
typedef Sample = ({double x, double y, double pressure});

const minWidth = 1.0, maxWidth = 6.0;

double width(double pressure) => minWidth + (maxWidth - minWidth) * pow(pressure.clamp(0, 1), 0.6);

/// A stroke being drawn: real points, plus one predicted tail that is replaced as a whole.
class StrokeBuilder {
  final points = <Sample>[];
  List<Sample> tail = const [];

  /// The finished part of the stroke, so a frame doesn't redraw every point.
  final _baked = InkImage();
  int _bakedTo = 0;
  static const _piece = 128;

  void add(Sample s) {
    points.add(s);
    tail = const [];
  }

  /// The tail reaches at most [maxAhead] points past the last real one.
  void predict(List<Sample> samples, {int maxAhead = 8}) =>
      tail = points.isEmpty ? const [] : samples.take(maxAhead).toList();

  /// Ends the stroke. The tail is dropped; only real points are simplified and returned.
  List<Sample> finish({double tolerance = 0.3}) {
    tail = const [];
    return simplify(points, tolerance);
  }

  void paint(Canvas canvas, Size size, double scale) {
    if (bakeInk && points.length > _bakedTo + _piece) {
      final from = _bakedTo;
      _bakedTo = points.length - 1;
      _baked.add(size, scale, (c) => drawInk(c, points, from, _bakedTo));
    }
    _baked.paint(canvas, scale);
    drawInk(canvas, points, _bakedTo, points.length - 1);
    if (tail.isNotEmpty) drawInk(canvas, [points.last, ...tail], 0, tail.length);
  }

  void dispose() => _baked.dispose();
}

/// Turned off by the spike, to show what finished ink costs when it is redrawn every frame.
bool bakeInk = true;

/// Ink that no longer changes, kept as one image the size of the window.
/// shortcut: one image for one zoom level, use tiles when the board can pan and zoom.
class InkImage {
  Image? image;

  void add(Size size, double scale, void Function(Canvas) draw) {
    final recorder = PictureRecorder(), old = image;
    final canvas = Canvas(recorder);
    if (old != null) canvas.drawImage(old, Offset.zero, Paint());
    canvas.scale(scale);
    draw(canvas);
    final picture = recorder.endRecording();
    image = picture.toImageSync((size.width * scale).ceil(), (size.height * scale).ceil());
    picture.dispose();
    old?.dispose();
  }

  void paint(Canvas canvas, double scale) {
    final i = image;
    if (i == null) return;
    canvas
      ..save()
      ..scale(1 / scale)
      ..drawImage(i, Offset.zero, Paint())
      ..restore();
  }

  void dispose() {
    image?.dispose();
    image = null;
  }
}

final _ink = Paint()
  ..color = const Color(0xFF000000)
  ..strokeCap = StrokeCap.round;

/// Draws the segments from point [from] to point [to]. A single point is a dot.
void drawInk(Canvas canvas, List<Sample> p, int from, int to) {
  if (p.isEmpty) return;
  if (p.length == 1) {
    canvas.drawCircle(Offset(p[0].x, p[0].y), max(1.5, width(p[0].pressure) / 2), _ink);
    return;
  }
  for (var i = from; i < to; i++) {
    _ink.strokeWidth = (width(p[i].pressure) + width(p[i + 1].pressure)) / 2;
    canvas.drawLine(Offset(p[i].x, p[i].y), Offset(p[i + 1].x, p[i + 1].y), _ink);
  }
}

/// How far [s] is from the segment [a] to [b], in pixels, counting position and line width.
double deviation(Sample s, Sample a, Sample b) {
  final dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy;
  final t = length == 0 ? 0.0 : (((s.x - a.x) * dx + (s.y - a.y) * dy) / length).clamp(0.0, 1.0);
  final x = s.x - a.x - t * dx, y = s.y - a.y - t * dy;
  final w = width(a.pressure) + t * (width(b.pressure) - width(a.pressure));
  return max(sqrt(x * x + y * y), (width(s.pressure) - w).abs());
}

/// Ramer-Douglas-Peucker with a list instead of recursion, so a long stroke can't overflow the stack.
List<Sample> simplify(List<Sample> p, double tolerance) {
  if (p.length < 3) return [...p];
  final keep = Uint8List(p.length)
    ..first = 1
    ..last = 1;
  final todo = [(0, p.length - 1)];
  while (todo.isNotEmpty) {
    final (a, b) = todo.removeLast();
    var worst = tolerance, at = -1;
    for (var i = a + 1; i < b; i++) {
      final d = deviation(p[i], p[a], p[b]);
      if (d > worst) (worst, at) = (d, i);
    }
    if (at < 0) continue;
    keep[at] = 1;
    todo
      ..add((a, at))
      ..add((at, b));
  }
  return [
    for (var i = 0; i < p.length; i++)
      if (keep[i] == 1) p[i],
  ];
}
