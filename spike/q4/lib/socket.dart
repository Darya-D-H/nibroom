// WebSockets whose TCP socket we keep. While `addStream` waits for a peer that
// doesn't read, Dart can't close the WebSocket, only the socket under it.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:q7_spike/handshake.dart' show maxFrame, randomBytes, without;

final socketOf = Expando<Socket>();

String _accept(String key) => base64.encode(
  const DartSha1()
      .hashSync(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
      .bytes,
);

WebSocket _wrap(Socket socket, {required bool server}) {
  final ws = WebSocket.fromUpgradedSocket(
    socket,
    serverSide: server,
    compression: CompressionOptions.compressionOff,
    maxPayloadLength: without == 'size' ? 1 << 30 : maxFrame,
  );
  socketOf[ws] = socket;
  return ws;
}

/// Null if the request was refused.
Future<WebSocket?> accept(HttpRequest r) async {
  final key = r.headers.value('sec-websocket-key');
  // A web page on this computer must not be able to connect.
  final page = r.headers.value('origin') != null && without != 'origin';
  if (page || key == null || !WebSocketTransformer.isUpgradeRequest(r)) {
    r.response.statusCode = HttpStatus.forbidden;
    await r.response.close();
    return null;
  }
  r.response
    ..statusCode = HttpStatus.switchingProtocols
    ..headers.set('connection', 'Upgrade')
    ..headers.set('upgrade', 'websocket')
    ..headers.set('sec-websocket-accept', _accept(key))
    ..headers.contentLength = 0;
  return _wrap(await r.response.detachSocket(), server: true);
}

Future<WebSocket> open(Uri uri, HttpClient client) async {
  final key = base64.encode(randomBytes(16));
  final r = await client.openUrl('GET', uri.replace(scheme: 'http'));
  r.headers
    ..set('connection', 'Upgrade')
    ..set('upgrade', 'websocket')
    ..set('sec-websocket-version', '13')
    ..set('sec-websocket-key', key);
  final response = await r.close();
  if (response.statusCode != HttpStatus.switchingProtocols ||
      response.headers.value('sec-websocket-accept') != _accept(key)) {
    throw const WebSocketException('not a board');
  }
  return _wrap(await response.detachSocket(), server: false);
}
