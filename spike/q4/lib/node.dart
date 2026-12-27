// One device: a member that can also host. The caller passes in advertisements
// in place of mDNS. Spike code: not reviewed, not for release.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:loro_crdt/loro_crdt.dart';
import 'package:q5_spike/board.dart';
import 'package:q5_spike/presence.dart';
import 'package:q7_spike/cpace.dart' show sameBytes;
import 'package:q7_spike/handshake.dart' hide Session;

import 'find.dart';
import 'link.dart';
import 'socket.dart';

class Timing {
  const Timing({
    this.settle = const Duration(seconds: 60),
    this.lastLook = const Duration(seconds: 3),
    this.attempt = const Duration(milliseconds: 500),
    this.prove = const Duration(seconds: 10),
    this.quiet = const Duration(seconds: 2),
    this.check = const Duration(seconds: 30),
    this.syncGap = const Duration(seconds: 5),
    this.handOver = const Duration(seconds: 15),
    this.tick = const Duration(seconds: 1),
  });
  final Duration settle, lastLook, attempt, prove, quiet, check;
  final Duration syncGap, handOver, tick;
}

const maxMembers = 15; // and the host: 16 people
const maxPending = 5, maxUnproven = 32;

class Ad {
  Ad(this.uri, this.sessionId);
  final String uri, sessionId; // sessionId is hex, so it sorts like the bytes
  String get key => '$uri $sessionId';
}

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// The Loro peer id comes from a secret token, so only its owner can claim it.
int peerOf(List<int> token) {
  final h = const DartSha256().hashSync(token).bytes;
  var v = 0;
  for (var i = 0; i < 8; i++) {
    v = v << 8 | h[i];
  }
  return v & 0x3fffffffffffffff;
}

/// Equal boards, equal text, whatever order the edits arrived in.
String stateHash(LoroDoc doc) {
  // Loro lists an empty root only on devices that have read it before.
  final content = doc.toJson()
    ..removeWhere(
      (_, v) =>
          without != 'roots' &&
          switch (v) {
            Map(isEmpty: true) || List(isEmpty: true) || '' => true,
            _ => false,
          },
    );
  return hex(
    const DartSha256().hashSync(utf8.encode(jsonEncode(_plain(content)))).bytes,
  );
}

Object? _plain(Object? v) => switch (v) {
  final Uint8List b => {'bytes': base64.encode(b)},
  final double d when !d.isFinite => {'number': '$d'},
  final Map<Object?, Object?> m => {
    for (final k in m.keys.cast<String>().toList()..sort()) k: _plain(m[k]),
  },
  final List<Object?> l => [for (final x in l) _plain(x)],
  _ => v,
};

Uint8List _version(VersionVector v) =>
    utf8.encode(jsonEncode({for (final e in v.entries) e.key: e.value}));
VersionVector _readVersion(Object? m) =>
    VersionVector((m! as Map<String, Object?>).cast<String, int>());

class Node {
  Node({
    required this.name,
    required this.boardId,
    required this.boardKey,
    required this.onEvent,
    this.limits = const Limits(),
    this.timing = const Timing(),
    this.addresses = const ['127.0.0.1'],
    Uint8List? content,
  }) {
    _open(content);
    _ticker = Timer.periodic(timing.tick, (_) => _tick());
  }

  final String name;
  final List<int> boardId;
  List<int> boardKey;
  final Limits limits;
  final Timing timing;

  /// Where others reach us, best first. The default stays on this computer.
  final List<String> addresses;
  final void Function(Map<String, Object?>) onEvent;
  late Timer _ticker;

  late List<int> _token;
  List<int> get tokenForTest => _token;
  late Board board;
  late String peerId;
  late Presence presence;

  /// Every opening gets a new peer id (ADR-007).
  void _open(Uint8List? content) {
    _token = randomBytes(16);
    board = Board(peerOf(_token));
    peerId = '${peerOf(_token)}';
    if (content != null) board.apply(content);
    presence = Presence(name);
  }

  final links = <Link>{};
  Link? upstream;
  String? _upstreamSession;
  Map<int, String> members = {};
  final states = <Link, _LinkState>{};

  bool get hosting => _host != null;
  Iterable<Link> get _members => links.where((l) => !states[l]!.isHost);

  void dispose() {
    _ticker.cancel();
    _paused = true;
    for (final l in [...links]) {
      l.end('gone');
    }
    _server?.close(force: true).ignore();
    _server = null;
    _host = null;
  }

  var _paused = false;

  // --- Local edits

  T edit<T>(T Function(Board) change) {
    final before = board.version;
    final result = change(board);
    _changed(board.updates(before), before, null);
    return result;
  }

  void show(String key, Object? value) {
    final data = presence.put(key, value);
    for (final l in links) {
      l.sendEphemeral(0, key, data);
    }
  }

  final _sinceChange = Stopwatch()..start();

  void _changed(Uint8List update, VersionVector before, Link? from) {
    _sinceChange.reset();
    for (final l in links) {
      if (l != from) l.sendUpdate(update, before);
    }
  }

  // --- Connections

  Future<void> _run(Link l, {String? theirPeer}) async {
    states[l] = _LinkState();
    l
      ..peerId = theirPeer
      ..export = board.updates
      ..onEnd = () => _drop(l);
    links.add(l);
    l.send(T.version, _version(board.version));
    try {
      await l.run((type, payload) => _handle(l, type, payload));
    } finally {
      _drop(l);
    }
  }

  void _drop(Link l) {
    if (!links.remove(l)) return;
    l.end('closed');
    final s = states.remove(l)!;
    presence.left('${l.number}');
    onEvent({'event': 'closed', 'name': l.name, 'reason': l.reason});
    if (_yieldingTo == l) _yieldingTo = null;
    s.release(this);
    if (hosting) _tellMembers();
    if (upstream == l) {
      upstream = null;
      _upstreamSession = null;
      onEvent({'event': 'hostLost', 'reason': l.reason});
      if (!_paused) search().ignore();
    }
  }

  void _handle(Link l, int type, Uint8List p) {
    final s = states[l]!;
    Map<String, Object?> json() =>
        jsonDecode(utf8.decode(p)) as Map<String, Object?>;
    switch (type) {
      case T.heartbeat:
        break;
      case T.bye:
        final why = utf8.decode(p);
        onEvent({'event': 'bye', 'name': l.name, 'reason': why});
        l.end('bye $why');
      case T.members when l == upstream:
        members = json().map((k, v) => MapEntry(int.parse(k), v! as String));
      case T.version:
        s.answer(this, l, _readVersion(json()));
      case T.sync:
        if (p.isEmpty) throw Refused('bad frame');
        s.parts.add(Uint8List.sublistView(p, 1));
        // A big board on slow Wi-Fi takes longer than the limit.
        if (without != 'patience') s.age.reset();
        if (s.parts.length > limits.assembled) throw Refused('too large');
        if (p[0] == 1) return;
        final blob = s.parts.takeBytes();
        if (blob.isNotEmpty) _receive(l, blob, first: !l.synced);
        if (!l.synced) {
          l.synced = true;
          onEvent({'event': 'synced', 'name': l.name});
          s.release(this);
        }
        s.checkSoon = true;
      case T.update:
        _receive(l, p);
      case T.stateHash:
        _compare(l, json());
      case T.ephemeral:
        if (p.length < 2 || p.length < 2 + p[1]) throw Refused('bad frame');
        // The connection says who sent it, never the message.
        final from = l == upstream && p[0] != 0 ? p[0] : l.number;
        final key = utf8.decode(p.sublist(2, 2 + p[1]));
        final data = p.sublist(2 + p[1]);
        presence.receive('$from', data);
        if (hosting) {
          for (final other in links) {
            if (other != l) other.sendEphemeral(l.number, key, data);
          }
        }
      case T.hosting when hosting:
        final m = json();
        s
          ..otherSession = m['sessionId']! as String
          ..otherSettled = m['settled']! as bool;
        if (s.toldSettled != settled) _tellHosting(l);
        _decide(l);
      case T.yield_ when hosting && s.isHost:
        _onYield(l);
      case T.accept when l == _yieldingTo:
        final m = json();
        _giveWay(l, Ad(m['uri']! as String, m['sessionId']! as String));
      case T.moved when l == upstream:
        final m = json();
        _follow(l, Ad(m['uri']! as String, m['sessionId']! as String)).ignore();
      case T.keyRotate when l == upstream:
        if (p.length != 32) throw Refused('bad frame');
        boardKey = Uint8List.fromList(p);
      default:
        onEvent({'event': 'ignored', 'type': type});
    }
  }

  // --- Updates

  void _receive(Link l, Uint8List blob, {bool first = false}) {
    final ImportBlobMetadata meta;
    try {
      meta = LoroDoc.decodeImportBlobMeta(blob, checkChecksum: true);
    } on LoroException {
      return _bad(l);
    }
    // For updates, Loro reads this from the edits themselves. A snapshot
    // carries it separately, where it could be forged.
    if (!meta.mode.toLowerCase().contains('update')) return _bad(l);
    final before = board.version;
    final fresh = {
      for (final e in meta.partialEndVersion.entries)
        if (e.value > (before[e.key] ?? 0)) e.key,
    };
    if (without != 'owner') {
      if (fresh.contains(peerId)) {
        // Edits in our name that we never made.
        _mismatch(l, 'our peer id');
        if (l != upstream) throw Refused('used another peer id');
        return;
      }
      for (final owner in links) {
        if (owner == l || !fresh.contains(owner.peerId)) continue;
        // Until the owner has synced, these may be real edits we lack.
        if (!owner.synced) {
          states[owner]!.held.add((l, blob));
          return;
        }
        onEvent({'event': 'forged', 'name': l.name, 'owner': owner.name});
        throw Refused('used another peer id');
      }
    }
    final ImportStatus status;
    try {
      status = board.doc.import(blob);
    } on LoroException catch (e) {
      // Probably the victim of a stolen peer id: not a without frame.
      if ('$e'.contains('UsedOpID')) return _mismatch(l, 'used edit number');
      return _bad(l);
    }
    if (status.pending != null) {
      Timer(timing.quiet, () {
        if (links.contains(l)) l.send(T.version, _version(board.version));
      });
    }
    if (board.version != before) _changed(blob, before, l);
  }

  void _bad(Link l) {
    if (++states[l]!.bad >= 3) throw Refused('bad updates');
    l.send(T.version, _version(board.version));
  }

  // --- Do the boards still match?

  (VersionVector, String)? _hashed;
  var hashesMade = 0;
  String _hash() {
    if (_hashed?.$1 != board.version) {
      hashesMade++;
      _hashed = (board.version, stateHash(board.doc));
    }
    return _hashed!.$2;
  }

  void checkNow() => _sendHash(upstream!); // For the tests.
  void _sendHash(Link l, {bool answer = false}) => l.sendHash({
    'version': {for (final e in board.version.entries) e.key: e.value},
    'hash': _hash(),
    'answer': answer,
  });

  void _compare(Link l, Map<String, Object?> m) {
    final theirs = _readVersion(m['version']);
    final answer = m['answer'] == true;
    if (theirs != board.version && without != 'eager') {
      // One side is only behind. Sync first, then the check runs again.
      // Unless the missing part is already on its way.
      final busy = l.syncing || states[l]!.parts.isNotEmpty;
      if (!answer && (!busy || without == 'busy')) {
        states[l]!.answer(this, l, theirs);
        l.send(T.version, _version(board.version));
      }
      return;
    }
    if (!answer) _sendHash(l, answer: true);
    if (m['hash'] == _hash() || without == 'hash') {
      onEvent({'event': 'match', 'name': l.name});
    } else {
      _mismatch(l, 'content');
    }
  }

  void _mismatch(Link l, String why) {
    final s = states[l]!;
    if (s.reported) return;
    s.reported = true;
    onEvent({'event': 'mismatch', 'name': l.name, 'why': why});
  }

  /// The old copy stays with the caller, as a separate board.
  Uint8List takeHostCopy() {
    final old = board.updates();
    _open(null);
    _hashed = null;
    upstream?.end('starting over');
    return old;
  }

  void _tick() {
    if (_paused) return;
    for (final l in [...links]) {
      final s = states[l]!;
      if (!l.synced && s.age.elapsed > timing.prove) {
        l.end('never synced'); // It would hold back others' updates forever.
        continue;
      }
      if (s.isHost && s.toldSettled != settled) _tellHosting(l);
      if (!l.dialed || !l.synced) continue;
      final quiet =
          _sinceChange.elapsed > timing.quiet &&
          s.sinceCheck.elapsed > timing.check &&
          s.checkedAt != board.version;
      final busy = (l.syncing || s.parts.isNotEmpty) && without != 'busy';
      if ((s.checkSoon || quiet) && !busy) {
        s.checkSoon = false;
        s.sinceCheck.reset();
        s.checkedAt = board.version;
        _sendHash(l);
      }
    }
    if (hosting) {
      _linkToOtherHosts();
    } else if (upstream == null && searching) {
      search().ignore();
    }
  }

  // --- Joining

  /// For a join that a person started. [known] boards switch to member mode.
  Future<void> joinAt(
    Uri uri, {
    String mode = 'pin',
    List<int> secret = const [],
    List<int>? sessionId,
    List<int>? hostKey,
  }) async {
    await _reach(uri);
    try {
      _attach(
        await _connect(
          uri,
          mode: mode,
          secret: secret,
          sessionId: sessionId,
          hostKey: hostKey == null
              ? null
              : SimplePublicKey(hostKey, type: KeyPairType.ed25519),
          limit: timing.prove,
        ),
      );
    } on Refused catch (e) {
      // The device just answered, so it is reachable.
      if (e.reason == 'timeout before connecting') throw Refused('timeout');
      rethrow;
    }
  }

  /// An address and a PIN. The board itself tells whether we are a member.
  Future<void> joinTyped(Uri uri, String pin) async {
    try {
      await joinAt(uri, secret: ascii.encode(pin));
    } on Refused catch (e) {
      if (e.reason != 'known board') rethrow;
      await joinAt(uri, mode: 'member', secret: boardKey);
    }
  }

  static Future<Uri> _reach(Uri uri) async {
    try {
      final s = await Socket.connect(uri.host, uri.port).timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw Refused('timeout before connecting'),
      );
      s.destroy();
    } on SocketException catch (e) {
      // Windows gives up by itself with "timed out" (10060).
      if (const {110, 60, 10060}.contains(e.osError?.errorCode)) {
        throw Refused('timeout before connecting');
      }
      rethrow;
    }
    return uri;
  }

  /// A scan. Looks for all addresses at once, joins the first that answers.
  Future<void> scan(Invite i) async {
    final member = sameBytes(i.boardId, boardId) && boardKey.isNotEmpty;
    final found = StreamController<Uri>();
    Object? error;
    var left = i.addresses.length;
    for (final a in i.addresses) {
      _reach(
        Uri(scheme: 'ws', host: a, port: i.port),
      ).then(found.add, onError: (Object e) => error = e).whenComplete(() {
        if (--left == 0) found.close();
      });
    }
    await for (final uri in found.stream) {
      try {
        return await joinAt(
          uri,
          mode: member ? 'member' : 'qr',
          secret: member ? boardKey : i.secret,
          sessionId: i.sessionId,
          hostKey: i.hostKey,
        );
      } on Refused catch (e) {
        if (e.reason != 'other session') rethrow; // Else: another device.
        error = e;
      }
    }
    throw error!;
  }

  Future<(Link, String)> _connect(
    Uri uri, {
    required String mode,
    required List<int> secret,
    required Duration limit,
    List<int>? sessionId,
    SimplePublicKey? hostKey,
  }) async {
    final session = await join(
      uri,
      mode: mode,
      secret: secret,
      boardId: mode == 'member' ? boardId : null,
      sessionId: sessionId,
      hostKey: hostKey,
      name: name,
      lines: null,
      extra: {'token': base64.encode(_token), 'peer': peerId},
      onReady: (id) {
        if (mode == 'pin' && boardKey.isNotEmpty && sameBytes(id, boardId)) {
          throw Refused('known board');
        }
      },
      open: open,
      deadline: limit,
    );
    boardKey = session.boardKey;
    return (
      Link(session.channel, 'host', limits, dialed: true),
      hex(session.hostSession),
    );
  }

  void _attach((Link, String) found) {
    final (l, session) = found;
    if (upstream != null || hosting) return l.end('not needed');
    upstream = l;
    _upstreamSession = session;
    onEvent({'event': 'joined', 'sessionId': session});
    _run(l).ignore();
  }

  // --- Finding a host again

  List<Ad> ads = const [];
  var searching = false;
  Future<void>? _search;
  final _failedProof = <String>{}, _dialing = <String>{};

  Future<(Link, String)?> _dial(Ad ad, Duration limit) async {
    if (!_dialing.add(ad.key)) return null;
    try {
      return await _connect(
        Uri.parse(ad.uri),
        mode: 'member',
        secret: boardKey,
        limit: limit,
      );
    } on Refused catch (e) {
      const proof = {
        'unknown key',
        'wrong secret',
        'host proof failed',
        'other board',
      };
      if (proof.contains(e.reason)) _failedProof.add(ad.key);
      return null;
    } catch (_) {
      return null;
    } finally {
      _dialing.remove(ad.key);
    }
  }

  Future<void> search() {
    searching = true;
    return _search ??= _searchAll().whenComplete(() => _search = null);
  }

  Future<void> _searchAll() async {
    final tries = <String, int>{};
    bool done() => _paused || upstream != null || hosting;
    Future<void> worker() async {
      while (!done()) {
        final open = [
          for (final a in ads)
            if (!_failedProof.contains(a.key) && !_dialing.contains(a.key)) a,
        ];
        if (open.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          continue;
        }
        final fewest = open.map((a) => tries[a.key] ?? 0).reduce(min);
        final next = [...open.where((a) => (tries[a.key] ?? 0) == fewest)];
        final ad = next[Random().nextInt(next.length)];
        tries[ad.key] = fewest + 1;
        if (fewest > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final found = await _dial(ad, timing.attempt * (1 << min(fewest, 3)));
        if (found != null) _attach(found);
      }
    }

    await Future.wait([for (var i = 0; i < 16; i++) worker()]);
  }

  // --- Hosting

  Host? _host;
  HttpServer? _server;
  final _hostingFor = Stopwatch();
  final _asking = <int, (String, Channel)>{};

  /// Approved or proven, but not a link yet. They count as members.
  final _admitting = <WebSocket>{};
  Channel? _lastJoin;
  final _proven = Expando<Map<String, dynamic>>();
  final unproven = <WebSocket>[];
  var _nextNumber = 1;

  bool get settled =>
      hosting && _hostingFor.elapsed >= timing.settle && _members.isNotEmpty;
  String? get session => hosting ? hex(_host!.sessionId) : _upstreamSession;
  String get uri => 'ws://${addresses.first}:${_server!.port}';
  String get pin => _host!.pin;

  Future<Invite> invite() async => Invite(
    addresses: addresses,
    port: _server!.port,
    boardId: boardId,
    sessionId: _host!.sessionId,
    secret: _host!.qrSecret,
    hostKey: (await _host!.signingKey.extractPublicKey()).bytes,
  );

  static String _newPin() => '${100000 + Random.secure().nextInt(900000)}';

  /// Only when a person taps "Host this board".
  Future<void> host({List<int>? sessionId}) async {
    if (hosting || upstream != null) return;
    if (searching) {
      await _search?.timeout(timing.lastLook, onTimeout: () {});
      if (hosting || upstream != null) return;
    }
    final host = Host(
      boardId: boardId,
      boardKey: boardKey,
      qrSecret: randomBytes(16),
      signingKey: await Ed25519().newKeyPair(),
      pin: _newPin(),
      lines: {},
      sessionId: sessionId,
      onEvent: (e) {
        if (e['event'] == 'ask') {
          _admitting.remove(_lastJoin!.ws);
          _asking[e['id']! as int] = (e['name']! as String, _lastJoin!);
        }
        onEvent(e['event'] == 'closed' ? {...e, 'event': 'refused'} : e);
      },
      onJoin: _onJoin,
      onMember: (channel, member) {
        _admitting.remove(channel.ws);
        final l = Link(channel, member, limits)
          ..number = _nextNumber = _nextNumber % 255 + 1;
        final done = _run(l, theirPeer: _proven[channel]!['peer'] as String);
        _tellMembers();
        return done;
      },
    );
    final local = addresses.first == '127.0.0.1';
    final server = local
        ? await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        : await HttpServer.bind(
            InternetAddress.anyIPv4,
            defaultPort,
          ).catchError((_) => HttpServer.bind(InternetAddress.anyIPv4, 0));
    server.listen((r) async {
      final ws = await accept(r).catchError((_) => null);
      if (ws == null) return;
      if (unproven.length >= maxUnproven) {
        socketOf[unproven.removeAt(0)]!.destroy();
      }
      unproven.add(ws);
      Timer(timing.prove, () {
        if (unproven.remove(ws)) socketOf[ws]!.destroy();
      });
      host.serve(ws).whenComplete(() {
        unproven.remove(ws);
        _admitting.remove(ws);
        _asking.removeWhere((_, a) => a.$2.ws == ws);
      });
    }, onError: (_) {});
    _host = host;
    _server = server;
    _hostingFor
      ..reset()
      ..start();
    onEvent({'event': 'hosting', 'uri': uri, 'sessionId': session});
  }

  /// The secret is proven, nobody has approved anything yet.
  String? _onJoin(Channel channel, Map<String, dynamic> m) {
    unproven.remove(channel.ws);
    final token = base64.decode(m['token'] as String);
    final peer = m['peer'] as String;
    if (peer == peerId ||
        without != 'claim' &&
            (token.length != 16 || peer != '${peerOf(token)}')) {
      return 'not your peer id';
    }
    _proven[channel] = m;
    // The same device again: its old connection is dead, we just don't know.
    final old = links.where((l) => l.peerId == peer).firstOrNull;
    if (old != null) {
      old.end('replaced');
      _drop(old);
    }
    if (_full) return 'full';
    if (_asking.length >= maxPending) return 'too many waiting';
    _lastJoin = channel;
    _admitting.add(channel.ws);
    return null;
  }

  bool get _full =>
      _members.length + _admitting.length >= maxMembers && without != 'cap';

  /// False: the board filled up while they waited.
  bool decide(String member, bool approve) {
    final id = _asking.entries.firstWhere((e) => e.value.$1 == member).key;
    final (_, channel) = _asking.remove(id)!;
    final ok = approve && !_full;
    if (ok) _admitting.add(channel.ws);
    _host!.decide(id, ok);
    return ok == approve;
  }

  void _tellMembers() {
    final m = {for (final l in links) '${l.number}': l.name};
    for (final l in _members) {
      l.sendJson(T.members, m);
    }
  }

  void _stopServer() {
    final s = session;
    _server!.close().ignore();
    _server = null;
    _host = null;
    _yieldingTo = null;
    onEvent({'event': 'stopped', 'sessionId': s});
  }

  /// The Stop button.
  Future<void> stop() async {
    if (!hosting) return;
    _stopServer();
    searching = false;
    await Future.wait([for (final l in links) l.bye('stopped')]);
  }

  Future<void> kick(String member) async {
    if (!hosting) return;
    boardKey = _host!.boardKey = randomBytes(32);
    _host!.newPin(_newPin());
    for (final l in [...links]) {
      if (states[l]!.isHost) {
        l.end('kicking');
      } else if (l.name == member) {
        l.bye('kicked', now: true).ignore();
      } else {
        l.send(T.keyRotate, boardKey);
      }
    }
  }

  // --- Two hosts (rules from ADR-003)

  Link? _yieldingTo;
  final _nextDial = <String, DateTime>{};

  void _linkToOtherHosts() {
    for (final ad in ads) {
      if (_dialing.length >= 16) return;
      // The higher sessionId dials, so two hosts don't open two links.
      if (ad.sessionId.compareTo(session!) >= 0) continue;
      if (_failedProof.contains(ad.key)) continue;
      if (states.values.any((s) => s.otherSession == ad.sessionId)) continue;
      if (_nextDial[ad.key]?.isAfter(DateTime.now()) ?? false) continue;
      _nextDial[ad.key] = DateTime.now().add(timing.attempt * 4);
      _dial(ad, timing.attempt).then((found) {
        if (found == null) return;
        final (l, _) = found;
        if (!hosting ||
            states.values.any((s) => s.otherSession == ad.sessionId)) {
          return l.end('not needed');
        }
        _run(l).ignore();
        states[l]!.otherSession = ad.sessionId;
        _tellHosting(l);
      });
    }
  }

  void _tellHosting(Link l) {
    if (l == _yieldingTo) return;
    states[l]!.toldSettled = settled;
    l.sendJson(T.hosting, {'sessionId': session, 'settled': settled});
    _decide(l);
  }

  void _decide(Link l) {
    final s = states[l]!, other = s.otherSettled, mine = s.toldSettled;
    if (other == null || mine == null || _yieldingTo != null) return;
    // The safety rule: a settled host never gives way automatically.
    if (mine) {
      if (other) onEvent({'event': 'linked', 'sessionId': s.otherSession});
      return;
    }
    if (other || session!.compareTo(s.otherSession!) > 0) {
      _yieldingTo = l;
      l.send(T.yield_);
    }
  }

  void _onYield(Link l) {
    final s = states[l]!;
    if (_yieldingTo == l) {
      if (session!.compareTo(s.otherSession!) > 0) return;
      _yieldingTo = null;
    }
    l.sendJson(T.accept, {'uri': uri, 'sessionId': session});
    s.otherSession = s.otherSettled = s.toldSettled = null;
    _tellMembers();
  }

  void _giveWay(Link winner, Ad ad) {
    _stopServer();
    upstream = winner;
    _upstreamSession = ad.sessionId;
    states[winner]!.otherSession = null;
    onEvent({'event': 'gaveWay', 'sessionId': ad.sessionId});
    // They stay connected through us until they have moved.
    for (final l in [...links]) {
      if (l == winner) continue;
      l.sendJson(T.moved, {'uri': ad.uri, 'sessionId': ad.sessionId});
      Timer(timing.handOver, () => l.bye('moved').ignore());
    }
  }

  Future<void> _follow(Link old, Ad ad) async {
    final found = await _dial(ad, timing.attempt * 4);
    if (upstream != old) return found?.$1.end('not needed');
    if (found == null) return old.end('could not move'); // Starts a search.
    upstream = null;
    _attach(found);
    old.end('moved');
  }

  Map<String, Object?> state() => {
    'elements': board.elements.length,
    'hash': stateHash(board.doc),
    'links': [for (final l in links) l.name],
    'session': session,
    'hosting': hosting,
    'rss': ProcessInfo.currentRss,
    'frames': {for (final l in links) l.name: l.framesIn},
  };
}

class _LinkState {
  final parts = BytesBuilder(copy: true);
  final age = Stopwatch()..start(), sinceCheck = Stopwatch()..start();
  final held = <(Link, Uint8List)>[];
  var reported = false, checkSoon = false, bad = 0;
  VersionVector? checkedAt;
  String? otherSession;
  bool? otherSettled, toldSettled;
  bool get isHost => otherSession != null;

  final _sinceAnswer = Stopwatch();
  VersionVector? _asked;

  /// Answers now, or once the time between two syncs has passed.
  void answer(Node n, Link l, VersionVector v) {
    // What they lack is already on its way. Sending it again each time they
    // ask fills the connection faster than it empties.
    if (_sinceAnswer.isRunning && l.syncing && without != 'again') return;
    final wait = n.timing.syncGap - _sinceAnswer.elapsed;
    if (!_sinceAnswer.isRunning || wait <= Duration.zero) {
      _sinceAnswer
        ..reset()
        ..start();
      return l.sendSync(n.board.updates(v));
    }
    if (_asked == null) {
      Timer(wait, () {
        final late = _asked!;
        _asked = null;
        if (n.links.contains(l)) answer(n, l, late);
      });
    }
    _asked = v;
  }

  void release(Node n) {
    for (final (from, blob) in [...held]) {
      if (!n.links.contains(from)) continue;
      try {
        n._receive(from, blob);
      } on Refused catch (e) {
        from.end(e.reason);
      }
    }
    held.clear();
  }
}
