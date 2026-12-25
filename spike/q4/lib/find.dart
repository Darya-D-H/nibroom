// What the host shows, what a joiner scans or types, and what errors mean.
import 'dart:io';
import 'dart:typed_data';

import 'package:q7_spike/handshake.dart' show Refused;

const defaultPort = 47800;
const _prefix = 'NIBROOM1:';
const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

class Invite {
  Invite({
    required this.addresses,
    required this.port,
    required this.boardId,
    required this.sessionId,
    required this.secret,
    required this.hostKey,
  });
  final List<String> addresses;
  final int port;
  final List<int> boardId, sessionId, secret, hostKey;

  String encode() {
    final ips = [
      for (final a in addresses.take(3)) ...InternetAddress(a).rawAddress,
    ];
    final data = [
      ips.length ~/ 4,
      ...ips,
      port >> 8,
      port & 255,
      ...boardId,
      ...sessionId,
      ...secret,
      ...hostKey,
    ];
    final out = StringBuffer(_prefix);
    var bits = 0, n = 0;
    for (final b in data) {
      bits = (bits << 8 | b) & 0xffff;
      for (n += 8; n >= 5; n -= 5) {
        out.write(_alphabet[bits >> (n - 5) & 31]);
      }
    }
    if (n > 0) out.write(_alphabet[bits << (5 - n) & 31]);
    return '$out';
  }

  /// Null for anything that isn't exactly one of our codes.
  static Invite? parse(String text) {
    if (!text.startsWith(_prefix) || text.length > 200) return null;
    final data = <int>[];
    var bits = 0, n = 0;
    for (final c in text.substring(_prefix.length).split('')) {
      final v = _alphabet.indexOf(c);
      if (v < 0) return null;
      bits = (bits << 5 | v) & 0xffff;
      n += 5;
      if (n >= 8) data.add(bits >> (n -= 8) & 255);
    }
    if (data.isEmpty || data[0] < 1 || data[0] > 3) return null;
    var at = 1 + data[0] * 4;
    if (data.length != at + 2 + 16 * 3 + 32) return null;
    List<int> take(int k) => data.sublist(at, at += k);
    final port = take(2);
    return Invite(
      addresses: [
        for (var i = 1; i < 1 + data[0] * 4; i += 4)
          InternetAddress.fromRawAddress(
            Uint8List.fromList(data.sublist(i, i + 4)),
          ).address,
      ],
      port: port[0] << 8 | port[1],
      boardId: take(16),
      sessionId: take(16),
      secret: take(16),
      hostKey: take(32),
    );
  }
}

/// What a person types: `192.168.1.20` or `192.168.1.20:5000`.
Uri? parseAddress(String text) {
  final m = RegExp(r'^\s*([\d.]+)(?::(\d{1,5}))?\s*$').firstMatch(text);
  if (m == null) return null;
  final ip = InternetAddress.tryParse(m[1]!);
  final port = int.parse(m[2] ?? '$defaultPort');
  if (ip?.type != InternetAddressType.IPv4 || port < 1 || port > 65535) {
    return null;
  }
  return Uri(scheme: 'ws', host: ip!.address, port: port);
}

/// The host can't tell that discovery failed, so all of it is always there.
List<(String, String)> hostScreen(Invite i, String pin) => [
  ('qr', i.encode()),
  (
    'address',
    [
      for (final a in i.addresses) i.port == defaultPort ? a : '$a:${i.port}',
    ].join('\n'),
  ),
  ('pin', pin),
  ('help', "Can't connect? Turn on this device's hotspot in Settings."),
];

/// Why a join that a person started didn't work.
String explain(Object error) => switch (error) {
  Refused(reason: 'timeout before connecting') =>
    "Found the board but can't reach it. This network may keep devices apart. "
        "Try a hotspot from the host's device.",
  Refused(reason: 'timeout') => "This host isn't responding.",
  Refused(reason: 'version') => 'Update Nibroom on both devices.',
  Refused(reason: 'full') => 'This board is full.',
  Refused(reason: 'host signature failed' || 'other session') =>
    "This isn't the host from the QR code.",
  Refused(reason: 'wrong secret') => 'Wrong PIN or old code.',
  SocketException() => 'This board is no longer hosted here.',
  _ => "Couldn't join.",
};
