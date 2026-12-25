// Hosts one board for one member over the Q7 connection.
// Prints JSON: the port first, then the board after every message.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:q5_spike/board.dart';
import 'package:q5_spike/presence.dart';
import 'package:q7_spike/handshake.dart';

Future<void> main(List<String> args) async {
  void emit(Object m) => stdout.writeln(jsonEncode(m));
  final board = Board(1)..create('sticky', {}, id: 'note', text: 'from host');
  final presence = Presence('host');
  final host = Host(
    boardId: base64.decode(args[0]),
    boardKey: base64.decode(args[1]),
    qrSecret: randomBytes(16),
    signingKey: await Ed25519().newKeyPair(),
    pin: '000000',
    lines: {},
    onEvent: (_) {},
    onMember: (channel, name) async {
      await channel.send({'doc': base64.encode(board.updates())});
      await channel.send({
        'eph': base64.encode(presence.put('cursor', [7, 8])),
      });
      while (true) {
        final m = await channel.read();
        if (m['doc'] case final String u) board.apply(base64.decode(u));
        if (m['eph'] case final String u)
          presence.receive(name, base64.decode(u));
        emit({'state': board.state(), 'drafts': presence.drafts(board)});
      }
    },
  );
  emit({'port': (await host.listen()).port, 'pid': pid});
}
