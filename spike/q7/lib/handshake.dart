// The Q7 handshake over a WebSocket: one CPace run for pin, qr and member mode.
// Spike code: not reviewed, not for release.
// shortcut: no 60 s timeouts and no cap of 5 waiting joiners, add them in the real host.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'cpace.dart';

const _version = 'nibroom/1';
const maxPinFailures = 10;

/// Dart's defaults are compression on and practically no size limit.
const maxFrame = 64 * 1024;
const _noCompression = CompressionOptions.compressionOff;

/// WITHOUT=<defense> removes one on purpose; the tests must notice.
final without = Platform.environment['WITHOUT'];
final _adJoiner = ascii.encode('joiner');
final _adHost = ascii.encode('host');

Uint8List randomBytes(int n) {
  final random = Random.secure();
  return Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
}

class Refused implements Exception {
  final String reason;
  Refused(this.reason);
  @override
  String toString() => 'Refused: $reason';
}

Future<List<int>> _hkdf(
  List<int> key,
  List<int> salt,
  String info,
  int n,
) async {
  final out = await Hkdf(hmac: Hmac.sha512(), outputLength: n).deriveKey(
    secretKey: SecretKey(key),
    nonce: salt,
    info: ascii.encode('$_version $info'),
  );
  return out.extractBytes();
}

Future<List<int>> keyIdOf(List<int> boardKey) =>
    _hkdf(boardKey, const [], 'key-id', 8);

List<int> _ci(
  String mode,
  List<int> boardId,
  List<int> sessionId,
  List<int> keyId,
) =>
    lv([ascii.encode(_version), ascii.encode(mode), boardId, sessionId, keyId]);

List<int> _signedBytes(
  List<int> sid,
  List<int> ci,
  List<int> ya,
  List<int> yb,
) => lv([ascii.encode('$_version host-signature'), sid, ci, ya, yb]);

/// Plain JSON until [secure] is called, AES-256-GCM frames after that.
class Channel {
  final WebSocket ws;
  final StreamIterator<dynamic> _in;
  late SecretKey _sendKey, _receiveKey;
  var _sent = 0, _received = 0;
  Future<void> _lastSend = Future.value();

  Channel(this.ws) : _in = StreamIterator(ws);

  void sendPlain(Map<String, Object?> m) => ws.add(jsonEncode(m));

  Future<Map<String, dynamic>> readPlain(String type) async {
    if (!await _in.moveNext()) throw Refused('closed');
    final data = _in.current;
    if (data is! String) throw Refused('unexpected frame');
    final m = jsonDecode(data) as Map<String, dynamic>;
    if (m['t'] == type) return m;
    throw Refused(
      m['t'] == 'refused' ? '${m['reason']}' : 'unexpected message',
    );
  }

  Future<void> secure(
    List<int> isk,
    List<int> sid, {
    required bool joiner,
  }) async {
    final j2h = SecretKey(await _hkdf(isk, sid, 'j2h', 32));
    final h2j = SecretKey(await _hkdf(isk, sid, 'h2j', 32));
    _sendKey = joiner ? j2h : h2j;
    _receiveKey = joiner ? h2j : j2h;
  }

  // The counter is never sent: both sides count, so a replayed, dropped or
  // reordered frame is decrypted with the wrong nonce and fails.
  static Uint8List _nonce(int counter) =>
      Uint8List(12)
        ..buffer.asByteData().setUint64(4, without == 'counter' ? 0 : counter);

  Future<void> send(Map<String, Object?> m) => _lastSend = _lastSend.then(
    (_) async => ws.add(await seal(utf8.encode(jsonEncode(m)))),
  );

  Future<Map<String, dynamic>> read() async =>
      jsonDecode(utf8.decode(await readBytes())) as Map<String, dynamic>;

  /// Encrypts the next frame. Frames must be sent in the order they are sealed.
  Future<Uint8List> seal(List<int> plain) async {
    final box = await AesGcm.with256bits().encrypt(
      plain,
      secretKey: _sendKey,
      nonce: _nonce(_sent++),
    );
    return Uint8List(plain.length + 16)
      ..setAll(0, box.cipherText)
      ..setAll(plain.length, box.mac.bytes);
  }

  Future<List<int>> readBytes() async {
    if (!await _in.moveNext()) throw Refused('closed');
    final data = _in.current;
    if (data is! List<int> || data.length < 16) throw Refused('bad frame');
    final split = data.length - 16;
    final box = SecretBox(
      data.sublist(0, split),
      nonce: _nonce(_received++),
      mac: Mac(data.sublist(split)),
    );
    try {
      return await AesGcm.with256bits().decrypt(box, secretKey: _receiveKey);
    } on SecretBoxAuthenticationError {
      throw Refused('bad frame');
    }
  }
}

List<int> _bytes(Map<String, dynamic> m, String field, int length) {
  final b = base64.decode(m[field] as String);
  if (b.length != length) throw Refused('bad $field');
  return b;
}

// --- Host

class Host {
  final List<int> boardId, qrSecret;
  List<int> boardKey;
  final SimpleKeyPair signingKey;
  final List<int> sessionId;
  final Set<String> lines; // stands in for the CRDT: merging is set union
  final void Function(Map<String, Object?>) onEvent;

  /// Takes over an admitted connection. Without it, the host only collects lines.
  final Future<void> Function(Channel channel, String name)? onMember;

  /// Called with JOIN once the secret is proven. Returns a reason to refuse.
  final String? Function(Channel channel, Map<String, dynamic> join)? onJoin;
  String pin;
  var _pinFailures = 0;
  var _nextRequest = 0;
  final _requests = <int, Completer<bool>>{};

  Host({
    required this.boardId,
    required this.boardKey,
    required this.qrSecret,
    required this.signingKey,
    required this.pin,
    required this.lines,
    required this.onEvent,
    this.onMember,
    this.onJoin,
    List<int>? sessionId,
  }) : sessionId = sessionId ?? randomBytes(16);

  bool get _paused => _pinFailures >= maxPinFailures;

  void newPin(String value) {
    pin = value;
    _pinFailures = 0;
  }

  void decide(int id, bool approve) => _requests.remove(id)?.complete(approve);

  Future<HttpServer> listen() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server
        .transform(
          WebSocketTransformer(
            compression: _noCompression,
            maxPayloadLength: maxFrame,
          ),
        )
        .listen(serve);
    return server;
  }

  Future<void> serve(WebSocket ws) async {
    final channel = Channel(ws);
    try {
      final key = boardKey;
      final name = await _handshake(channel, key);
      // Someone kicked during their own handshake must not slip through.
      if (!identical(key, boardKey)) throw Refused('key changed');
      if (onMember != null) return await onMember!(channel, name);
      while (true) {
        lines.addAll(((await channel.read())['lines'] as List).cast());
        onEvent({
          'event': 'lines',
          'lines': [...lines],
        });
      }
    } catch (e) {
      // Anything a peer sends wrong ends its connection, never the host.
      onEvent({'event': 'closed', 'reason': '$e'});
      await ws.close();
    }
  }

  Never _refuse(Channel c, String reason) {
    c.sendPlain({'t': 'refused', 'reason': reason});
    throw Refused(reason);
  }

  Future<String> _handshake(Channel c, List<int> boardKey) async {
    final hello = await c.readPlain('hello');
    if (hello['version'] != _version) _refuse(c, 'version');
    final mode = hello['mode'] as String;
    final nonceJ = _bytes(hello, 'nonce', 16);
    var keyId = const <int>[];
    final List<int> secret;
    switch (mode) {
      case 'pin':
        if (_paused) _refuse(c, 'paused');
        secret = ascii.encode(pin);
      case 'qr':
        secret = qrSecret;
      case 'member':
        keyId = _bytes(hello, 'keyId', 8);
        if (!sameBytes(keyId, await keyIdOf(boardKey)))
          _refuse(c, 'unknown key');
        secret = boardKey;
      default:
        _refuse(c, 'mode');
    }

    final nonceH = randomBytes(16);
    c.sendPlain({
      't': 'ready',
      'boardId': base64.encode(boardId),
      'sessionId': base64.encode(sessionId),
      'nonce': base64.encode(nonceH),
    });
    final sid = [...nonceJ, ...nonceH];
    final ci = _ci(mode, boardId, sessionId, keyId);

    final ya = _bytes(await c.readPlain('share'), 'y', 32);
    final scalar = randomBytes(32);
    final yb = await scalarMult(scalar, await generator(secret, ci, sid));
    final isk = await deriveIsk(
      scalar: scalar,
      peerShare: ya,
      sid: sid,
      transcript: lv([ya, _adJoiner, yb, _adHost]),
    );
    final expected = await confirmTag(isk, sid, ya, _adJoiner);
    c.sendPlain({'t': 'share', 'y': base64.encode(yb)});

    final tag = _bytes(await c.readPlain('confirm'), 'tag', 64);
    // No await between the pause check and the count, so guesses sent in
    // parallel can't get past the limit.
    if (mode == 'pin' && _paused) _refuse(c, 'paused');
    if (!sameBytes(tag, expected)) {
      if (mode == 'pin') _pinFailures++;
      _refuse(c, 'wrong secret');
    }

    final signature = mode == 'qr'
        ? await Ed25519().sign(
            _signedBytes(sid, ci, ya, yb),
            keyPair: signingKey,
          )
        : null;
    c.sendPlain({
      't': 'confirm',
      'tag': base64.encode(await confirmTag(isk, sid, yb, _adHost)),
      if (signature != null) 'signature': base64.encode(signature.bytes),
    });
    await c.secure(isk, sid, joiner: false);

    final join = await c.read();
    final name = join['name'] as String;
    if (onJoin?.call(c, join) case final String reason) {
      await c.send({'t': 'denied', 'reason': reason});
      throw Refused(reason);
    }
    if (mode != 'member') {
      final id = _nextRequest++;
      final answer = _requests[id] = Completer<bool>();
      onEvent({'event': 'ask', 'id': id, 'name': name});
      if (!await answer.future) {
        await c.send({'t': 'denied'});
        throw Refused('denied');
      }
    }
    onEvent({'event': 'admitted', 'name': name, 'mode': mode});
    await c.send({
      't': 'welcome',
      'key': base64.encode(boardKey),
      'lines': [...lines],
    });
    return name;
  }
}

// --- Joiner

class Session {
  final Channel channel;
  final List<int> boardId, boardKey, hostSession;
  final Set<String> lines;
  Session._(
    this.channel,
    this.boardId,
    this.boardKey,
    this.hostSession,
    this.lines,
  );

  Future<void> sendLines(Iterable<String> more) {
    lines.addAll(more);
    return channel.send({
      'lines': [...more],
    });
  }

  /// Completes when the host closes the connection.
  Future<void> get closed => channel._in.moveNext();
  Future<void> close() => channel.ws.close();
}

/// [boardId] is required in member mode; [sessionId] and [hostKey] come from
/// the QR code. [lines] are only ever sent after a member proof succeeds.
Future<Session> join(
  Uri uri, {
  required String mode,
  required List<int> secret,
  required String name,
  List<int>? boardId,
  List<int>? sessionId,
  SimplePublicKey? hostKey,
  Set<String>? lines = const {}, // Null: the caller sends its own messages.
  Map<String, Object?> extra = const {},
  void Function(List<int> boardId)? onReady,
  Future<WebSocket> Function(Uri uri, HttpClient client)? open,
  Duration? deadline,
}) {
  if (mode == 'member' && boardId == null) throw ArgumentError('boardId');
  if (mode == 'qr' && (sessionId == null || hostKey == null))
    throw ArgumentError('qr');
  final client = HttpClient();
  WebSocket? ws;
  final session = () async {
    ws = open != null
        ? await open(uri, client)
        : await WebSocket.connect(
            '$uri',
            customClient: client,
            compression: _noCompression,
            maxPayloadLength: maxFrame,
          );
    try {
      return await _join(
        ws!,
        mode,
        secret,
        name,
        boardId,
        sessionId,
        hostKey,
        lines,
        extra,
        onReady,
      );
    } catch (_) {
      ws!.close().ignore();
      rethrow;
    }
  }();
  if (deadline == null) return session;
  // One limit for the whole attempt, so a slow fake can't stretch it message by message.
  return session.timeout(
    deadline,
    onTimeout: () {
      client.close(force: true);
      ws?.close().ignore();
      throw Refused(ws == null ? 'timeout before connecting' : 'timeout');
    },
  );
}

Future<Session> _join(
  WebSocket ws,
  String mode,
  List<int> secret,
  String name,
  List<int>? boardId,
  List<int>? sessionId,
  SimplePublicKey? hostKey,
  Set<String>? lines,
  Map<String, Object?> extra,
  void Function(List<int>)? onReady,
) async {
  final c = Channel(ws);
  final nonceJ = randomBytes(16);
  final keyId = mode == 'member' ? await keyIdOf(secret) : const <int>[];
  c.sendPlain({
    't': 'hello',
    'version': _version,
    'mode': mode,
    'nonce': base64.encode(nonceJ),
    if (mode == 'member') 'keyId': base64.encode(keyId),
  });
  final ready = await c.readPlain('ready');
  final hostBoard = _bytes(ready, 'boardId', 16);
  final hostSession = _bytes(ready, 'sessionId', 16);
  onReady?.call(hostBoard); // May throw: a known board needs member mode.
  if (boardId != null && !sameBytes(boardId, hostBoard))
    throw Refused('other board');
  if (sessionId != null && !sameBytes(sessionId, hostSession))
    throw Refused('other session');
  final sid = [...nonceJ, ..._bytes(ready, 'nonce', 16)];
  final ci = _ci(mode, hostBoard, hostSession, keyId);

  final scalar = randomBytes(32);
  final ya = await scalarMult(scalar, await generator(secret, ci, sid));
  c.sendPlain({'t': 'share', 'y': base64.encode(ya)});
  final yb = _bytes(await c.readPlain('share'), 'y', 32);
  final isk = await deriveIsk(
    scalar: scalar,
    peerShare: yb,
    sid: sid,
    transcript: lv([ya, _adJoiner, yb, _adHost]),
  );
  c.sendPlain({
    't': 'confirm',
    'tag': base64.encode(await confirmTag(isk, sid, ya, _adJoiner)),
  });

  final confirm = await c.readPlain('confirm');
  if (!sameBytes(
    _bytes(confirm, 'tag', 64),
    await confirmTag(isk, sid, yb, _adHost),
  )) {
    throw Refused('host proof failed');
  }
  if (mode == 'qr' &&
      !await Ed25519().verify(
        _signedBytes(sid, ci, ya, yb),
        signature: Signature(
          _bytes(confirm, 'signature', 64),
          publicKey: hostKey!,
        ),
      )) {
    throw Refused('host signature failed');
  }
  await c.secure(isk, sid, joiner: true);

  await c.send({'t': 'join', 'name': name, ...extra});
  final welcome = await c.read();
  if (welcome['t'] != 'welcome') {
    throw Refused('${welcome['reason'] ?? 'denied'}');
  }
  final session = Session._(
    c,
    hostBoard,
    _bytes(welcome, 'key', 32),
    hostSession,
    {...(welcome['lines'] as List).cast<String>()},
  );
  if (mode == 'member' && lines != null) await session.sendLines(lines);
  return session;
}
