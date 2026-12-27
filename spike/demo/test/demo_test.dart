@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Two real app processes with hidden windows. Build first:
/// flutter build windows --debug -t tool/check.dart
void main() {
  test('two windows sync a stroke and a sticky note', () async {
    final dir = Directory('build/check').absolute;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final exe = File('build/windows/x64/runner/Debug/demo_spike.exe').absolute.path;
    final output = StringBuffer();
    final apps = <Process>[];
    addTearDown(() {
      for (final p in apps) {
        p.kill();
      }
    });
    for (final role in ['host', 'guest']) {
      final p = await Process.start(exe, [role, dir.path], environment: {'NIBROOM_HIDDEN': '1'});
      apps.add(p);
      for (final s in [p.stdout, p.stderr]) {
        s.transform(utf8.decoder).listen((text) => output.write('$role: $text'));
      }
    }
    await Future.wait([for (final p in apps) p.exitCode]).timeout(
      const Duration(seconds: 90),
      onTimeout: () => fail('the apps did not finish\n$output'),
    );
    Map<String, dynamic> read(String role) {
      final f = File('${dir.path}/$role.json');
      if (!f.existsSync()) fail('$role did not finish\n$output');
      return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    }

    final host = read('host'), guest = read('guest');
    expect(host['hash'], guest['hash']);
    for (final r in [host, guest]) {
      expect(r['mine'], lessThan(80), reason: 'own ink is on the canvas');
      expect(r['theirs'], lessThan(80), reason: "the other's ink is on the canvas");
      expect(r['paper'], 255, reason: 'no ink where nobody drew');
      expect(r['message'], '');
    }
  });
}
