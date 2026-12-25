import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Ed25519;
import 'package:loro_crdt/loro_crdt.dart';
import 'package:q4_spike/link.dart';
import 'package:q4_spike/node.dart';
import 'package:q7_spike/handshake.dart' hide Session;
import 'package:q7_spike/handshake.dart' as q7 show Session;
import 'package:test/test.dart';

const ms = Duration(milliseconds: 1);
const fastLimits = Limits(
  heartbeat: Duration(milliseconds: 100),
  silence: Duration(milliseconds: 600),
);
const fast = Timing(
  settle: Duration(milliseconds: 1200),
  lastLook: Duration(milliseconds: 200),
  prove: Duration(seconds: 2),
  quiet: Duration(milliseconds: 150),
  check: Duration(milliseconds: 400),
  syncGap: Duration(milliseconds: 100),
  handOver: Duration(seconds: 2),
  tick: Duration(milliseconds: 50),
);

Future<void> pause(int n) => Future<void>.delayed(ms * n);
Future<void> until(
  String what,
  FutureOr<bool> Function() ok, {
  int seconds = 10,
}) async {
  final clock = Stopwatch()..start();
  while (!await ok()) {
    if (clock.elapsed.inSeconds >= seconds)
      fail('timed out waiting until $what');
    await pause(10);
  }
}

class Device {
  late final Node node;
  final events = <Map<String, Object?>>[];
  int count(String e) => events.where((x) => x['event'] == e).length;
  Map<String, Object?> last(String e) =>
      events.lastWhere((x) => x['event'] == e);
  String get hash => stateHash(node.board.doc);
  String note(String text) =>
      node.edit((b) => b.create('sticky', {}, text: text));
}

class Net {
  final boardId = randomBytes(16), boardKey = randomBytes(32);
  final devices = <Device>[];

  Device add(
    String name, {
    Timing timing = fast,
    Limits limits = fastLimits,
    List<int>? key,
    List<int>? id,
    Uint8List? content,
  }) {
    final d = Device();
    d.node = Node(
      name: name,
      boardId: id ?? boardId,
      boardKey: key ?? boardKey,
      limits: limits,
      timing: timing,
      content: content,
      onEvent: d.events.add,
    );
    devices.add(d);
    addTearDown(d.node.dispose);
    return d;
  }

  /// Everyone sees everyone, like working mDNS.
  void publish([List<Device>? seen]) {
    final ads = [
      for (final d in seen ?? devices)
        if (d.node.hosting) Ad(d.node.uri, d.node.session!),
    ];
    for (final d in seen ?? devices) {
      d.node.ads = ads;
    }
  }
}

/// Joins in member mode and waits for the first sync.
Future<void> join_(Device d, Device host) async {
  final n = d.count('synced');
  await d.node.joinAt(
    Uri.parse(host.node.uri),
    mode: 'member',
    secret: d.node.boardKey,
  );
  await until('${d.node.name} synced', () => d.count('synced') > n);
  await until(
    'host synced',
    () => host.node.links
        .where((l) => l.name == d.node.name)
        .any((l) => l.synced),
  );
}

Future<List<int>> net2key() async =>
    (await (await Ed25519().newKeyPair()).extractPublicKey()).bytes;

abstract final class LoroDocs {
  static LoroDoc edit(String peer, String text) => LoroDoc()
    ..peerId = peer
    ..getMap('elements').set('c', text)
    ..commit();
}

/// A modified client: a real handshake, then whatever it likes.
class Rogue {
  Rogue(this.session, this.token);
  final q7.Session session;
  final List<int> token;
  final got = <(int, Uint8List)>[];
  var closed = false;
  WebSocket get ws => session.channel.ws;

  static Future<Rogue> join_(
    Net net,
    Uri uri, {
    String name = 'rogue',
    List<int>? token,
    String? peer,
  }) async {
    token ??= randomBytes(16);
    final s = await join(
      uri,
      mode: 'member',
      secret: net.boardKey,
      boardId: net.boardId,
      name: name,
      lines: null,
      extra: {
        'token': base64.encode(token),
        'peer': peer ?? '${peerOf(token)}',
      },
    );
    return Rogue(s, token);
  }

  void listen() => () async {
    try {
      while (true) {
        final f = Uint8List.fromList(await session.channel.readBytes());
        got.add((f[1], f.sublist(2)));
      }
    } catch (_) {
      closed = true;
    }
  }().ignore();

  Future<void> frame(int type, [List<int> payload = const []]) async =>
      ws.add(await session.channel.seal(Link.frame(type, payload)));

  /// What an honest device sends first.
  Future<void> greet(LoroDoc doc) async {
    await frame(T.version, utf8.encode(jsonEncode(doc.oplogVersion)));
    await frame(T.sync, [0, ...doc.exportUpdates()]);
  }
}

class HostProcess {
  HostProcess(this.process);
  final Process process;
  final events = <Map<String, dynamic>>[];
  late final Uri uri;
  static final exe = 'build/node/bundle/bin/node.exe';

  static Future<HostProcess> start(Net net, {bool fast = false}) async {
    final p = HostProcess(await Process.start(File(exe).absolute.path, []));
    addTearDown(() => p.process.kill());
    p.process.stderr.transform(utf8.decoder).listen(stderr.write);
    p.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) => p.events.add(jsonDecode(l) as Map<String, dynamic>));
    p.command({
      'boardId': base64.encode(net.boardId),
      'boardKey': base64.encode(net.boardKey),
      'fast': fast,
    });
    p.uri = Uri.parse((await p.event('hosting'))['uri'] as String);
    return p;
  }

  void command(Map<String, Object?> m) => process.stdin.writeln(jsonEncode(m));
  Future<Map<String, dynamic>> event(
    String name, {
    int index = 0,
    int seconds = 20,
  }) async {
    await until(
      name,
      () => events.where((e) => e['event'] == name).length > index,
      seconds: seconds,
    );
    return events.where((e) => e['event'] == name).elementAt(index);
  }

  var _states = 0;
  Future<Map<String, dynamic>> state() {
    command({'cmd': 'state'});
    return event('state', index: _states++);
  }
}
