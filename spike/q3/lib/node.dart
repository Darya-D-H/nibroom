// One device in the Q3 design: a member that can also host.
// Lines of text stand in for the CRDT (merging is set union), and the caller
// passes in advertisements in place of mDNS. Spike code: not for release.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:q7_spike/handshake.dart';

class Timing {
  final Duration heartbeat, silence, settle, lastLook, attempt;
  const Timing({
    this.heartbeat = const Duration(seconds: 5),
    this.silence = const Duration(seconds: 15),
    this.settle = const Duration(seconds: 60),
    this.lastLook = const Duration(seconds: 3),
    this.attempt = const Duration(milliseconds: 500),
  });
}

const parallelAttempts = 16;

class Ad {
  final String uri, sessionId; // sessionId is hex, so it sorts like the bytes
  Ad(this.uri, this.sessionId);
  String get key => '$uri $sessionId';
}

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// An encrypted connection to a member, to our host, or to another host.
class Peer {
  final Channel channel;
  final String name;
  final heard = Stopwatch()..start();
  // Set when both ends host: what each side last told the other.
  String? otherSession;
  bool? otherSettled, toldSettled;
  Peer(this.channel, this.name);
  bool get isHost => otherSession != null;

  /// A dead connection is noticed by [heard], so a failed send is ignored.
  void send(Map<String, Object?> m) => channel.send(m).ignore();
  void close() => channel.ws.close().ignore();
}

class Node {
  final String name;
  final List<int> boardId;
  final Set<String> lines;
  final Timing timing;
  final bool shuffle, lie;
  final void Function(Map<String, Object?>) onEvent;
  List<int> boardKey;
  List<Ad> ads = const [];

  Host? _host;
  HttpServer? _server;
  final _hostingFor = Stopwatch();
  final peers = <Peer>{};
  Peer? _upstream; // our host, when we are not hosting
  Peer? _yieldingTo;
  final _failedProof = <String>{};
  final _dialing = <String>{};
  Future<void>? _search;
  var lineFrames = 0;

  Node({
    required this.name,
    required this.boardId,
    required this.boardKey,
    required this.lines,
    required this.timing,
    required this.onEvent,
    this.shuffle = true,
    this.lie = false,
  }) {
    Timer.periodic(timing.heartbeat, (_) => _tick());
  }

  bool get hosting => _host != null;
  Iterable<Peer> get _members => peers.where((p) => !p.isHost);

  /// Only this device's own view counts here, never what another host claims.
  bool get settled =>
      lie ||
      hosting && _hostingFor.elapsed >= timing.settle && _members.isNotEmpty;

  String? get hostSession => hosting ? hex(_host!.sessionId) : _upstreamSession;
  String? _upstreamSession;

  void _tick() {
    for (final p in [...peers]) {
      if (p.heard.elapsed > timing.silence) {
        _drop(p);
      } else {
        p.send({'t': 'ping'});
        if (p.isHost && p.toldSettled != settled) _tellHosting(p);
      }
    }
    if (hosting) {
      _linkToOtherHosts();
    } else if (_upstream == null) {
      search();
    }
  }

  // --- Lines

  void add(Iterable<String> more) => _merge(more, null);

  void _merge(Iterable<String> incoming, Peer? from) {
    final fresh = [...incoming.where((l) => !lines.contains(l))];
    // Passing on only what is new is what stops loops between linked hosts.
    if (fresh.isEmpty) return;
    lines.addAll(fresh);
    for (final p in peers) {
      if (p != from) _sendLines(p, fresh);
    }
  }

  void _sendLines(Peer p, List<String> some) {
    lineFrames++;
    p.send({'t': 'lines', 'lines': some});
  }

  // --- Connections

  Future<void> _run(Peer p) async {
    peers.add(p);
    // Anything added between WELCOME and this moment would otherwise be missed.
    _sendLines(p, [...lines]);
    try {
      while (true) {
        final m = await p.channel.read();
        p.heard.reset();
        _handle(p, m);
      }
    } catch (_) {
      // Closed, silent or malformed: the peer is gone either way.
    } finally {
      _drop(p);
    }
  }

  void _drop(Peer p) {
    if (!peers.remove(p)) return;
    p.close();
    if (_yieldingTo == p) _yieldingTo = null;
    if (_upstream == p) {
      _upstream = null;
      _upstreamSession = null;
      onEvent({'event': 'searching'});
      search();
    }
  }

  void _handle(Peer p, Map<String, dynamic> m) {
    switch (m['t']) {
      case null || 'lines':
        _merge((m['lines'] as List).cast(), p);
      case 'ping':
        break;
      case 'hosting' when hosting:
        p.otherSession = m['sessionId'] as String;
        p.otherSettled = m['settled'] as bool;
        if (p.toldSettled != settled) _tellHosting(p);
        _decide(p);
      case 'yield' when hosting && p.isHost:
        _onYield(p);
      case 'accept' when p == _yieldingTo:
        _giveWay(p, Ad(m['uri'] as String, m['sessionId'] as String));
      case 'moved' when p == _upstream:
        _follow(p, Ad(m['uri'] as String, m['sessionId'] as String));
      case 'key' when p == _upstream:
        boardKey = base64.decode(m['key'] as String);
      default:
        onEvent({'event': 'refused', 'type': m['t']});
        throw Refused('unexpected message');
    }
  }

  Future<Peer?> _dial(Ad ad, Duration limit) async {
    if (!_dialing.add(ad.key)) return null;
    try {
      final session = await join(
        Uri.parse(ad.uri),
        mode: 'member',
        secret: boardKey,
        boardId: boardId,
        name: name,
        lines: lines,
        deadline: limit,
      );
      _merge(session.lines, null);
      return Peer(session.channel, 'host');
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
      return null; // refused connection, garbage, or a host that just died
    } finally {
      _dialing.remove(ad.key);
    }
  }

  // --- Finding a host

  /// Runs until a host is found or this device starts hosting.
  Future<void> search() =>
      _search ??= _searchAll().whenComplete(() => _search = null);

  Future<void> _searchAll() async {
    final tries = <String, int>{};
    final random = Random();
    bool done() => _upstream != null || hosting;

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
        final ad = next[shuffle ? random.nextInt(next.length) : 0];
        tries[ad.key] = fewest + 1;
        // A closed port fails at once. Don't hammer it.
        if (fewest > 0)
          await Future<void>.delayed(const Duration(milliseconds: 100));
        final peer = await _dial(ad, timing.attempt * (1 << min(fewest, 3)));
        if (peer == null) continue;
        if (done()) {
          peer.close();
        } else {
          _attach(peer, ad);
        }
      }
    }

    await Future.wait([for (var i = 0; i < parallelAttempts; i++) worker()]);
  }

  void _attach(Peer peer, Ad ad) {
    _upstream = peer;
    _upstreamSession = ad.sessionId;
    onEvent({'event': 'joined', 'sessionId': ad.sessionId});
    _run(peer);
  }

  Future<void> _follow(Peer old, Ad ad) async {
    final peer = await _dial(ad, timing.attempt);
    if (peer == null || _upstream != old) {
      peer?.close();
      _drop(old); // starts a search if it was still our host
      return;
    }
    _attach(peer, ad);
    peers.remove(old);
    old.close();
  }

  // --- Hosting

  /// Runs only when a person taps "Host this board".
  Future<void> host() async {
    if (hosting || _upstream != null) return;
    await _search?.timeout(timing.lastLook, onTimeout: () {});
    if (hosting || _upstream != null) return;
    final host = Host(
      boardId: boardId,
      boardKey: boardKey,
      qrSecret: randomBytes(16),
      signingKey: await Ed25519().newKeyPair(),
      pin: '${100000 + Random.secure().nextInt(900000)}',
      lines: lines,
      sessionId: lie ? List.filled(16, 0) : null,
      onEvent: (_) {},
      onMember: (channel, member) => _run(Peer(channel, member)),
    );
    final server = await host.listen();
    if (hosting || _upstream != null) return server.close().ignore();
    _host = host;
    _server = server;
    _hostingFor
      ..reset()
      ..start();
    onEvent({
      'event': 'hosting',
      'uri': _uri(server),
      'sessionId': hostSession,
    });
  }

  static String _uri(HttpServer s) => 'ws://127.0.0.1:${s.port}';

  void _stopHosting() {
    final session = hostSession;
    _server!.close().ignore();
    _server = null;
    _host = null;
    _yieldingTo = null;
    onEvent({'event': 'stopped', 'sessionId': session});
  }

  void stop() {
    if (!hosting) return;
    _stopHosting();
    for (final p in [...peers]) {
      _drop(p);
    }
    search();
  }

  void kick(String member) {
    if (!hosting) return;
    boardKey = _host!.boardKey = randomBytes(32);
    _host!.newPin('${100000 + Random.secure().nextInt(900000)}');
    for (final p in [...peers]) {
      if (p.isHost || p.name == member) {
        _drop(p);
      } else {
        p.send({'t': 'key', 'key': base64.encode(boardKey)});
      }
    }
  }

  // --- Two hosts

  final _nextDial = <String, DateTime>{};
  final _linkTries = <String, int>{};

  void _linkToOtherHosts() {
    final byTries = [...ads]
      ..sort(
        (a, b) => (_linkTries[a.key] ?? 0).compareTo(_linkTries[b.key] ?? 0),
      );
    for (final ad in byTries) {
      // Fakes must not make a host open hundreds of connections at once.
      if (_dialing.length >= parallelAttempts) return;
      // The higher sessionId dials, so two hosts don't open two links.
      if (ad.sessionId.compareTo(hostSession!) >= 0) continue;
      if (_failedProof.contains(ad.key)) continue;
      if (peers.any((p) => p.otherSession == ad.sessionId)) continue;
      if (_nextDial[ad.key]?.isAfter(DateTime.now()) ?? false) continue;
      final tries = _linkTries[ad.key] ?? 0;
      _linkTries[ad.key] = tries + 1;
      _nextDial[ad.key] = DateTime.now().add(
        timing.attempt * (2 << min(tries, 2)),
      );
      _dial(ad, timing.attempt).then((peer) {
        if (peer == null) return;
        if (!hosting || peers.any((p) => p.otherSession == ad.sessionId)) {
          return peer.close();
        }
        peer.otherSession = ad.sessionId;
        _tellHosting(peer);
        _run(peer);
      });
    }
  }

  void _tellHosting(Peer p) {
    if (p == _yieldingTo) return;
    p.toldSettled = settled;
    p.send({
      't': 'hosting',
      'sessionId': hostSession,
      'settled': p.toldSettled,
    });
    _decide(p);
  }

  void _decide(Peer p) {
    final other = p.otherSettled, mine = p.toldSettled;
    if (other == null || mine == null || _yieldingTo != null || lie) return;
    // The safety rule: a settled host never gives way automatically.
    if (mine) {
      if (other) onEvent({'event': 'linked', 'sessionId': p.otherSession});
      return;
    }
    if (other || hostSession!.compareTo(p.otherSession!) > 0) {
      _yieldingTo = p;
      p.send({'t': 'yield'});
    }
  }

  void _onYield(Peer p) {
    if (_yieldingTo == p) {
      // Both sent it at once: the lower sessionId stays.
      if (hostSession!.compareTo(p.otherSession!) > 0) return;
      _yieldingTo = null;
    }
    p.send({'t': 'accept', 'uri': _uri(_server!), 'sessionId': hostSession});
    p
      ..otherSession = null
      ..otherSettled = null
      ..toldSettled = null;
  }

  void _giveWay(Peer winner, Ad ad) {
    _stopHosting();
    _upstream = winner;
    _upstreamSession = ad.sessionId;
    winner.otherSession = null;
    onEvent({'event': 'gaveWay', 'sessionId': ad.sessionId});
    for (final p in [...peers]) {
      if (p == winner) continue;
      if (p.isHost) {
        _drop(p);
      } else {
        p.send({'t': 'moved', 'uri': ad.uri, 'sessionId': ad.sessionId});
        Timer(const Duration(seconds: 2), () => _drop(p));
      }
    }
  }

  Map<String, Object?> state() => {
    'hosting': hosting,
    'settled': settled,
    'hostSession': hostSession,
    'members': [
      for (final p in _members)
        if (p != _upstream) p.name,
    ],
    'links': [
      for (final p in peers)
        if (p.isHost) p.otherSession,
    ],
    'lines': [...lines],
    'key': base64.encode(boardKey),
    'lineFrames': lineFrames,
  };
}
