// Host process. First stdin line: JSON config. Later lines: commands.
// Prints one JSON event per line.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:q7_spike/handshake.dart';

Future<void> main() async {
  final input = stdin.transform(utf8.decoder).transform(const LineSplitter());
  void emit(Map<String, Object?> event) => stdout.writeln(jsonEncode(event));
  Host? host;
  await for (final line in input) {
    final m = jsonDecode(line) as Map<String, dynamic>;
    if (host == null) {
      final signingKey = await Ed25519().newKeyPair();
      host = Host(
        boardId: base64.decode(m['boardId'] as String),
        boardKey: base64.decode(m['boardKey'] as String),
        qrSecret: base64.decode(m['qrSecret'] as String),
        signingKey: signingKey,
        pin: m['pin'] as String,
        lines: {...(m['lines'] as List).cast<String>()},
        onEvent: emit,
      );
      final server = await host.listen();
      emit({
        'event': 'listening',
        'port': server.port,
        'pid': pid,
        'sessionId': base64.encode(host.sessionId),
        'hostKey': base64.encode((await signingKey.extractPublicKey()).bytes),
      });
    } else if (m['cmd'] == 'newPin') {
      host.newPin(m['pin'] as String);
      emit({'event': 'newPin'});
    } else {
      host.decide(m['id'] as int, m['cmd'] == 'approve');
    }
  }
}
