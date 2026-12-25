// One encrypted connection after WELCOME: frames, queue, limits, heartbeat.
// Spike code for docs/design/Q4-transport-and-discovery.md: not for release.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart' show VersionVector;
import 'package:q7_spike/handshake.dart';

import 'socket.dart';

const wireVersion = 1;

abstract final class T {
  static const bye = 4, heartbeat = 5, members = 6;
  static const version = 10, sync = 11, update = 12, stateHash = 13;
  static const ephemeral = 20;
  static const hosting = 30, yield_ = 31, accept = 32, moved = 33;
  static const keyRotate = 40;

  /// v0.2. A v0.1 device ignores them, like any type it doesn't know.
  static const assetRequest = 50, assetChunk = 51, assetMissing = 52;
}

class Limits {
  const Limits({
    this.heartbeat = const Duration(seconds: 5),
    this.silence = const Duration(seconds: 15),
    this.stuck = const Duration(seconds: 30),
    this.frames = 200,
    this.burstFrames = 1000,
    this.bytes = 2 << 20,
    this.burstBytes = 4 << 20,
    this.waitingUpdates = 4 << 20,
    this.assembled = 200 << 20,
  });
  final Duration heartbeat, silence, stuck;
  final int frames, burstFrames, bytes, burstBytes;
  final int waitingUpdates, assembled;
}

/// What a frame holds besides version (1), type (1) and tag (16).
const maxPayload = maxFrame - 18;

class Link {
  Link(this.channel, this.name, this.limits, {this.dialed = false});
  final Channel channel;
  final String name;
  final Limits limits;

  /// We connected to them. This side starts the state-hash checks.
  final bool dialed;

  // Set by the node.
  int number = 0;
  String? peerId;
  var synced = false;

  final _control = <Uint8List>[], _updates = <Uint8List>[];
  final _ephemeral = <(int, String), Uint8List>{};
  final _sync = <(Uint8List, int)>[];
  var _waiting = 0;
  VersionVector? _behindFrom;

  /// Exports what they lack since a version. Set by the node.
  late Uint8List Function(VersionVector since) export;

  /// Runs while the socket doesn't take the next frame.
  final _stuck = Stopwatch();

  /// Called at once, even if closing the socket takes longer.
  void Function()? onEnd;

  Completer<void>? _wake;
  var closed = false, framesIn = 0, bytesIn = 0;
  final _heard = Stopwatch()..start();
  Timer? _beat, _listen;
  final _drained = <Completer<void>>[];

  // --- Sending

  static Uint8List frame(int type, [List<int> payload = const []]) =>
      Uint8List(payload.length + 2)
        ..[0] = wireVersion
        ..[1] = type
        ..setAll(2, payload);

  void send(int type, [List<int> payload = const []]) =>
      _add(() => _control.add(frame(type, payload)));
  void sendJson(int type, Object? m) => send(type, utf8.encode(jsonEncode(m)));

  /// [before]: the version without this update, in case it must be dropped.
  void sendUpdate(Uint8List u, VersionVector before) => _add(() {
    if (_behindFrom != null) return;
    if (u.length > maxPayload) return _sync.add((u, 0));
    if (_waiting + u.length > limits.waitingUpdates) {
      _behindFrom = _firstWaiting ?? before;
      _updates.clear();
      _waiting = 0;
      return;
    }
    if (_updates.isEmpty) _firstWaiting = before;
    _waiting += u.length;
    _updates.add(frame(T.update, u));
  });
  VersionVector? _firstWaiting;
  Uint8List? _bye;

  /// Behind the updates it talks about, never ahead of them.
  void sendHash(Object? m) => _add(() {
    final f = frame(T.stateHash, utf8.encode(jsonEncode(m)));
    _waiting += f.length - 2;
    _updates.add(f);
  });

  /// A big update is still on its way, so versions can't be equal yet.
  bool get syncing => _sync.isNotEmpty || _behindFrom != null;

  /// Only the newest value per sender and key waits.
  void sendEphemeral(int from, String key, Uint8List data) => _add(() {
    final k = utf8.encode(key);
    _ephemeral[(from, key)] = frame(T.ephemeral, [
      from,
      k.length,
      ...k,
      ...data,
    ]);
  });

  void sendSync(Uint8List blob) => _add(() => _sync.add((blob, 0)));

  void _add(void Function() change) {
    if (closed) return;
    change();
    if (without == 'queue') {
      for (var f = _next(); f != null; f = _next()) {
        final frame = f;
        _plain = _plain.then((_) async {
          channel.ws.add(await channel.seal(frame));
        });
      }
    }
    _wake?.complete();
    _wake = null;
  }

  Future<void> _plain = Future.value(), _sending = Future.value();

  Uint8List? _next() {
    if (_control.isNotEmpty) return _control.removeAt(0);
    if (_updates.isNotEmpty) {
      final f = _updates.removeAt(0);
      _waiting -= f.length - 2;
      return f;
    }
    if (_behindFrom case final v?) {
      _behindFrom = null;
      _sync.add((export(v), 0));
    }
    if (_ephemeral.isNotEmpty) return _ephemeral.remove(_ephemeral.keys.first);
    if (_sync.isEmpty) {
      final last = _bye;
      _bye = null;
      return last;
    }
    final (blob, at) = _sync.removeAt(0);
    final end = min(at + maxPayload - 1, blob.length);
    if (end < blob.length) _sync.insert(0, (blob, end));
    return frame(T.sync, [
      end < blob.length ? 1 : 0,
      ...Uint8List.sublistView(blob, at, end),
    ]);
  }

  /// The socket pulls: a slow reader makes frames wait here, not in the socket.
  Stream<Uint8List> _frames() async* {
    while (true) {
      final f = _next();
      if (f != null) {
        _stuck
          ..reset()
          ..start();
        yield await channel.seal(f);
        continue;
      }
      _stuck
        ..stop()
        ..reset();
      for (final d in _drained) {
        d.complete();
      }
      _drained.clear();
      if (closed) return;
      await (_wake ??= Completer()).future;
    }
  }

  // --- Receiving

  /// Runs until the connection ends. [handle] may throw to end it.
  Future<void> run(void Function(int type, Uint8List payload) handle) async {
    if (without != 'queue') {
      _sending = channel.ws
          .addStream(_frames())
          .then((_) {})
          .catchError((_) {});
    }
    _beat = Timer.periodic(limits.heartbeat, (_) => send(T.heartbeat));
    // Checking only at each heartbeat could notice up to 5 s late.
    _listen = Timer.periodic(limits.silence ~/ 30, (_) {
      if (_heard.elapsed > limits.silence && without != 'silence') {
        end('silent');
      }
      if (_stuck.elapsed > limits.stuck && without != 'stuck')
        end('not reading');
    });
    final clock = Stopwatch()..start();
    var frames = limits.burstFrames.toDouble();
    var bytes = limits.burstBytes.toDouble();
    try {
      while (!closed) {
        final f = Uint8List.fromList(await channel.readBytes());
        _heard.reset();
        framesIn++;
        bytesIn += f.length;
        if (f.length < 2 || f[0] != wireVersion) throw Refused('bad frame');
        handle(f[1], Uint8List.sublistView(f, 2));

        // Over the limit: read later. TCP then makes the sender wait.
        final s = clock.elapsedMicroseconds / 1e6;
        clock.reset();
        frames =
            min(limits.burstFrames.toDouble(), frames + s * limits.frames) - 1;
        bytes =
            min(limits.burstBytes.toDouble(), bytes + s * limits.bytes) -
            f.length;
        final wait = max(-frames / limits.frames, -bytes / limits.bytes);
        if (wait > 0 && !dialed && without != 'slow') {
          await Future<void>.delayed(
            Duration(microseconds: (wait * 1e6).ceil()),
          );
          _heard.reset(); // We were the ones not listening.
        }
      }
    } on Object catch (e) {
      reason ??= e is Refused ? e.reason : '$e';
    } finally {
      end(reason ?? 'closed');
    }
  }

  String? reason;

  void end(String why) {
    if (closed) return;
    reason ??= why;
    closed = true;
    _beat?.cancel();
    _listen?.cancel();
    _control.clear();
    _updates.clear();
    _ephemeral.clear();
    _sync.clear();
    _behindFrom = null;
    _wake?.complete();
    _wake = null;
    _sending
        .timeout(const Duration(seconds: 1))
        .then(
          (_) => channel.ws.close().ignore(),
          onError: (_) => socketOf[channel.ws]?.destroy(),
        );
    onEnd?.call();
  }

  /// BYE comes last, so that the last edits arrive before it. After a second,
  /// or with [now], it goes first.
  Future<void> bye(String why, {bool now = false}) async {
    if (closed) return;
    final done = Completer<void>(), f = frame(T.bye, utf8.encode(why));
    _drained.add(done);
    _add(() => now ? _control.insert(0, f) : _bye = f);
    if (without != 'queue') {
      await done.future.timeout(
        const Duration(seconds: 1),
        onTimeout: () {
          if (_bye != null) _control.insert(0, _bye!);
          _bye = null;
        },
      );
    }
    // Let them close first: closing now could cut off the last frame.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    end('bye $why');
  }
}
