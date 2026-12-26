import 'dart:developer';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

/// Windows calls for the simulated pen. `calloc` comes from the C runtime, so no package is needed.
final _user = DynamicLibrary.open('user32.dll');
final _gdi = DynamicLibrary.open('gdi32.dll');
final _calloc = DynamicLibrary.open('ucrtbase.dll')
    .lookupFunction<Pointer<Uint8> Function(Size, Size), Pointer<Uint8> Function(int, int)>('calloc');
final _create = _user.lookupFunction<IntPtr Function(Uint32, Uint32, Uint32), int Function(int, int, int)>(
  'CreateSyntheticPointerDevice',
);
final _destroy = _user.lookupFunction<Void Function(IntPtr), void Function(int)>(
  'DestroySyntheticPointerDevice',
);
final _inject = _user
    .lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32), int Function(int, Pointer<Uint8>, int)>(
      'InjectSyntheticPointerInput',
    );
final _findWindow = _user
    .lookupFunction<
      IntPtr Function(Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>)
    >('FindWindowW');
final _setWindowPos = _user
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32),
      int Function(int, int, int, int, int, int, int)
    >('SetWindowPos');
final _clientToScreen = _user
    .lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>(
      'ClientToScreen',
    );
final _windowFromPoint = _user.lookupFunction<IntPtr Function(Int64), int Function(int)>('WindowFromPoint');
final _ancestor = _user.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>(
  'GetAncestor',
);
final _getDc = _user.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
final _getPixel = _gdi.lookupFunction<Uint32 Function(IntPtr, Int32, Int32), int Function(int, int, int)>(
  'GetPixel',
);

final _metric = _user.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');
final _cursor = _user.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>(
  'GetCursorPos',
);

const penInverted = 2, penEraser = 4, penBarrel = 1;
const _new = 1, _inRange = 2, _inContact = 4, _down = 0x10000, _update = 0x20000, _up = 0x40000;

/// One step of a simulated pen, in physical pixels inside the window's client area.
class Step {
  const Step(
    this.x,
    this.y, {
    this.pressure = 512,
    this.tilt = 20,
    this.flags = 0,
    this.touching = true,
    this.waitUs = 4167,
  });
  final int x, y, pressure, tilt, flags, waitUs;
  final bool touching;
}

/// The window named [title], moved to the front so the simulated pen can't touch another program.
int prepareWindow(String title, int width, int height) {
  final name = _calloc(title.length + 1, 2);
  name.cast<Uint16>().asTypedList(title.length).setAll(0, title.codeUnits);
  final window = _findWindow(nullptr, name);
  if (window == 0) throw StateError('no window named $title');
  _setWindowPos(window, -1, 80, 80, width, height, 0x40);
  return window;
}

typedef StrokeTimes = ({List<int> injected, int? onScreen, int polls});

/// Plays [strokes] on another thread and returns, for each, when every step was injected and,
/// if [watch], when the first ink could be read back from the screen.
Future<List<StrokeTimes>> play(
  int window,
  List<List<Step>> strokes, {
  bool watch = false,
  int gapUs = 40000,
  bool jitter = true,
}) => Isolate.run(() {
  var device = _create(3, 1, 3);
  if (device == 0) throw StateError('no simulated pen');
  final origin = _calloc(8, 1), info = _calloc(152, 1), dc = _getDc(0);
  final data = ByteData.sublistView(info.asTypedList(152));
  // Windows counts simulated positions from the corner of all screens together, not the main one.
  final left = _metric(76), top = _metric(77);
  final random = Random(1);
  final result = <StrokeTimes>[];

  void send(Step s, int flags) {
    _clientToScreen(window, (origin..asTypedList(8).fillRange(0, 8, 0)));
    final o = ByteData.sublistView(origin.asTypedList(8));
    final x = s.x + o.getInt32(0, Endian.little), y = s.y + o.getInt32(4, Endian.little);
    // The pen must never land on another program.
    if (_ancestor(_windowFromPoint((y << 32) | (x & 0xFFFFFFFF)), 2) != window) {
      throw StateError('another window is in the way');
    }
    info.asTypedList(152).fillRange(0, 152, 0);
    void put(int offset, int value) => data.setInt32(offset, value, Endian.little);
    put(0, 3);
    put(8, 3);
    put(20, flags);
    put(40, x - left);
    put(44, y - top);
    // While hovering, every eraser is only inverted. The eraser flag means contact.
    put(104, flags & _inContact == 0 && s.flags & penEraser != 0 ? penInverted : s.flags);
    put(108, 0xF);
    put(112, s.pressure);
    put(120, s.tilt);
    if (_inject(device, info, 1) == 0) throw StateError('injection refused');
  }

  /// Whether the pen is really hovering over our window.
  bool inPlace(Step s) {
    _cursor(origin);
    final o = ByteData.sublistView(origin.asTypedList(8));
    final x = o.getInt32(0, Endian.little), y = o.getInt32(4, Endian.little);
    _clientToScreen(window, (origin..asTypedList(8).fillRange(0, 8, 0)));
    return x == s.x + o.getInt32(0, Endian.little) && y == s.y + o.getInt32(4, Endian.little);
  }

  void waitUntil(int time) {
    while (Timeline.now < time) {}
  }

  try {
    // An eraser doesn't move the mouse pointer, so the place is checked with a plain pen first.
    final probe = Step(strokes.first.first.x, strokes.first.first.y);
    send(probe, _new | _inRange | _update);
    final giveUp = Timeline.now + 1000000;
    for (var i = 1; !inPlace(probe); i++) {
      if (Timeline.now > giveUp) throw StateError('the pen is not over the window');
      waitUntil(Timeline.now + 10000);
      send(Step(probe.x + i % 2, probe.y), _inRange | _update);
    }
    // A real pen must leave before it can come back as an eraser, so this starts with a new one.
    send(probe, _update);
    _destroy(device);
    waitUntil(Timeline.now + 100000);
    device = _create(3, 1, 3);
    if (device == 0) throw StateError('no simulated pen');
    for (final steps in strokes) {
      final first = steps.first;
      send(first, _new | _inRange | _update);
      waitUntil(Timeline.now + gapUs + (jitter ? random.nextInt(16000) : 0));
      final injected = <int>[];
      int? onScreen;
      var polls = 0, touching = false, next = Timeline.now;
      final sx = ByteData.sublistView(origin.asTypedList(8)).getInt32(0, Endian.little) + first.x;
      final sy = ByteData.sublistView(origin.asTypedList(8)).getInt32(4, Endian.little) + first.y;
      for (final s in steps) {
        waitUntil(next);
        final flags = s.touching
            ? _inRange | _inContact | (touching ? _update : _down)
            : _inRange | (touching ? _up : _update);
        injected.add(Timeline.now);
        send(s, flags);
        touching = s.touching;
        if (watch && injected.length == 1) {
          while (Timeline.now < injected[0] + 200000) {
            polls++;
            if (_getPixel(dc, sx, sy) & 0xFF < 128) {
              onScreen = Timeline.now;
              break;
            }
          }
          next = Timeline.now;
        }
        next += s.waitUs;
      }
      waitUntil(next);
      if (touching) send(steps.last, _inRange | _up);
      send(steps.last, _update);
      result.add((injected: injected, onScreen: onScreen, polls: polls));
    }
  } finally {
    _destroy(device);
  }
  return result;
});
