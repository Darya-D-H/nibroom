import 'dart:async';
import 'dart:isolate';

import 'board.dart';

/// Runs [body] in its own isolate, so an endless loop fails instead of hanging.
Future<String> guarded(String library, FutureOr<String> Function(Make) body,
    {Duration limit = const Duration(seconds: 10)}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_run, (port.sendPort, library, body));
  try {
    final r = await port.first.timeout(limit, onTimeout: () => (false, 'HANG'));
    final (ok, text) = r as (bool, String);
    if (!ok) throw StateError(text);
    return text;
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

Future<void> _run((SendPort, String, FutureOr<String> Function(Make)) a) async {
  try {
    await loadLibrary(a.$2);
    a.$1.send((true, await a.$3(libraries[a.$2]!)));
  } catch (e, s) {
    final where = '$s'.split('\n').where((l) => l.contains('package:')).take(3);
    final text = '$e';
    a.$1.send((false, '${text.length > 300 ? text.substring(0, 300) : text}\n${where.join('\n')}'));
  }
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void equal(Object? a, Object? b, [String what = '']) =>
    check('$a' == '$b', '$what\n  got      $a\n  expected $b');
