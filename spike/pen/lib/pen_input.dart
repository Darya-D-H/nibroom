import 'dart:math';

import 'stroke.dart';

/// Turns Stylet's native points and Flutter's pointer events for one pen into one stroke.
///
/// Native points win, because Flutter drops some. Flutter's are used when native ones
/// never arrive or stop, and [warnings] says so.
class PenStroke {
  final builder = StrokeBuilder();
  final warnings = <String>[];
  int native = 0, flutter = 0;

  /// Flutter points since the last native one. The first repeats that native point.
  final _pending = <Sample>[];
  bool _fallback = false;

  /// Flutter points without a native one before the stroke falls back.
  /// shortcut: checked with a simulated pen on Windows only, check on every platform in Phase 2.
  static const patience = 4;

  void addNative(Sample s) {
    native++;
    if (_fallback) return; // Mixing the two again would draw points twice.
    builder.add(s);
    _pending.clear();
  }

  void addFlutter(Sample s) {
    flutter++;
    if (_fallback) return builder.add(s);
    _pending.add(s);
    if (_pending.length >= patience) _fallBack();
  }

  List<Sample> finish() {
    if (native == 0 && flutter > 0 && !_fallback) _fallBack();
    return builder.finish();
  }

  void _fallBack() {
    _fallback = true;
    warnings.add(native == 0 ? 'no native pen data' : 'native pen data stopped');
    final last = builder.points.lastOrNull;
    for (final s in _pending) {
      final repeated = last != null && (s.x - last.x).abs() < 1 && (s.y - last.y).abs() < 1;
      if (!repeated) builder.add(s);
    }
    _pending.clear();
  }
}

/// Notices, while the pen hovers or draws, that native points don't come. A pen that is only
/// light or upright doesn't count, because this looks at arrival and not at values.
class NativeWatch {
  int silent = 0, longest = 0;
  void native() => silent = 0;
  void flutter() => longest = max(longest, ++silent);
  bool get fallenBack => longest >= PenStroke.patience;
}

/// The rule as first written: a pen whose pressure and tilt are always 0 has fallen back.
bool alwaysZero(Iterable<({double pressure, double tilt})> events) =>
    events.isNotEmpty && events.every((e) => e.pressure == 0 && e.tilt == 0);

enum TouchUse { draw, pan, ignore }

/// Pen-only mode. A finger never draws once a pen has been used.
class PenOnly {
  bool _penSeen = false, _penDown = false;
  final _fingers = <int>{};

  /// Returns the touches whose drawing must be thrown away: the palm often lands before the pen.
  Set<int> penDown() {
    _penSeen = _penDown = true;
    final palm = {..._fingers};
    _fingers.clear();
    return palm;
  }

  void penUp() => _penDown = false;

  TouchUse touchDown(int id) {
    if (_penDown) return TouchUse.ignore;
    _fingers.add(id);
    if (_fingers.length >= 2) return TouchUse.pan;
    return _penSeen ? TouchUse.ignore : TouchUse.draw;
  }

  void touchUp(int id) => _fingers.remove(id);
}
