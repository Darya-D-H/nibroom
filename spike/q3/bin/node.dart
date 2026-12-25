// One device as a process. First stdin line: JSON config. Later lines: commands.
// Prints one JSON event per line.
import 'dart:convert';
import 'dart:io';

import 'package:q3_spike/node.dart';

Future<void> main() async {
  void emit(Map<String, Object?> event) => stdout.writeln(jsonEncode(event));
  Duration ms(Object? n) => Duration(milliseconds: n as int);
  Node? node;
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final m = jsonDecode(line) as Map<String, dynamic>;
    if (node == null) {
      node = Node(
        name: m['name'] as String,
        boardId: base64.decode(m['boardId'] as String),
        boardKey: base64.decode(m['boardKey'] as String),
        lines: {...(m['lines'] as List).cast<String>()},
        shuffle: m['shuffle'] as bool,
        lie: m['lie'] as bool,
        timing: Timing(
          heartbeat: ms(m['heartbeat']),
          silence: ms(m['silence']),
          settle: ms(m['settle']),
          lastLook: ms(m['lastLook']),
        ),
        onEvent: emit,
      );
      continue;
    }
    switch (m['cmd']) {
      case 'ads':
        node.ads = [
          for (final a in m['ads'] as List)
            Ad(a['uri'] as String, a['sessionId'] as String),
        ];
      case 'add':
        node.add([m['line'] as String]);
      case 'host':
        node.host().ignore();
      case 'stop':
        node.stop();
      case 'kick':
        node.kick(m['name'] as String);
      case 'freeze':
        // Adds a line and stops the whole process before it can be sent.
        node.add([m['line'] as String]);
        sleep(ms(m['ms']));
      case 'state':
        emit({'event': 'state', 'id': m['id'], ...node.state()});
    }
  }
}
