// A host as its own process, to freeze it and to measure its memory.
// First stdin line: config. Later lines: commands. Prints JSON events.
import 'dart:convert';
import 'dart:io';

import 'package:q4_spike/link.dart';
import 'package:q4_spike/node.dart';

Future<void> main() async {
  void emit(Map<String, Object?> e) => stdout.writeln(jsonEncode(e));
  Node? node;
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final m = jsonDecode(line) as Map<String, dynamic>;
    if (node == null) {
      node = Node(
        name: 'host',
        boardId: base64.decode(m['boardId'] as String),
        boardKey: base64.decode(m['boardKey'] as String),
        limits: m['fast'] == true
            ? const Limits(
                heartbeat: Duration(milliseconds: 200),
                silence: Duration(milliseconds: 800),
              )
            : const Limits(),
        onEvent: emit,
      );
      await node.host();
      continue;
    }
    switch (m['cmd']) {
      case 'freeze': // The process hangs; its connections stay open.
        sleep(Duration(milliseconds: m['ms'] as int));
      case 'strokes':
        final n = m['n'] as int;
        for (var i = 0; i < n; i++) {
          node.edit(
            (b) => b.create('rect', {'fill': 'x' * (m['size'] as int)}),
          );
          if (i % 20 == 19) await Future<void>.delayed(Duration.zero);
        }
        emit({'event': 'drawn'});
      case 'state':
        emit({'event': 'state', ...node.state()});
    }
  }
}
