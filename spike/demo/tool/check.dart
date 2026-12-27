// The demo app, with a test that uses it like a person: real taps, typing, and drawing, but only
// inside this process. Nothing reaches the mouse, the keyboard, or another window.
// Arguments: host or guest, and a folder both can use.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:demo_spike/main.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:q4_spike/node.dart';

void main(List<String> args) {
  final [role, dir] = args;
  final host = role == 'host';
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  HttpOverrides.global = null; // The test binding blocks connections.

  testWidgets(role, (t) async {
    Future<void> until(String what, bool Function() ok, {int seconds = 20}) async {
      for (var i = 0; !ok(); i++) {
        if (i > seconds * 20) fail('$role timed out waiting until $what');
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> tell(String name, String text) async {
      final f = File('$dir/$name.tmp')..writeAsStringSync(text);
      f.renameSync('$dir/$name'); // The other side never sees half a file.
    }

    await t.pumpWidget(const Demo(network: false));
    if (host) {
      await t.tap(find.text('Host a board'));
      final shown = find.textContaining('PIN ');
      await until('the PIN shows', () => shown.evaluate().isNotEmpty);
      final node = t.state<DemoState>(find.byType(Demo)).node!;
      await tell('address', '${Uri.parse(node.uri).authority}\n${node.pin}');
      await until('someone asks', () => find.text('Let in').evaluate().isNotEmpty);
      await t.tap(find.text('Let in'));
    } else {
      final f = File('$dir/address');
      await until('the host is ready', f.existsSync);
      final [address, pin] = f.readAsLinesSync();
      await t.enterText(find.byType(EditableText).at(0), address);
      await t.enterText(find.byType(EditableText).at(1), pin);
      await t.pump();
      await t.tap(find.text('Join'));
    }
    final state = t.state<DemoState>(find.byType(Demo));
    await until('connected', () => state.node?.links.any((l) => l.synced) ?? false);
    await t.pump();

    // Each draws one line on its own side of the canvas, then adds a note.
    final canvas = t.getTopLeft(find.byKey(canvasKey));
    final mine = host ? const Offset(300, 60) : const Offset(500, 60);
    final theirs = host ? const Offset(500, 60) : const Offset(300, 60);
    final pen = await t.startGesture(canvas + mine);
    for (var i = 1; i <= 20; i++) {
      await pen.moveBy(const Offset(4, 10));
      await t.pump(const Duration(milliseconds: 8));
    }
    await pen.up();
    await t.enterText(find.byType(EditableText).last, 'Note from the $role');
    await t.pump();
    await t.tap(find.text('Add note'));

    final other = host ? 'guest' : 'host';
    final board = state.node!.board;
    // Short, because a lost edit would be repaired by the state check a few seconds later.
    await until(
      "the other's stroke and note show",
      () => board.visible().length == 4 && find.text('Note from the $other').evaluate().isNotEmpty,
      seconds: 2,
    );
    await t.pump(const Duration(milliseconds: 200));

    // What is really on this window's canvas.
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.descendant(of: find.byKey(canvasKey), matching: find.byType(RepaintBoundary)).first,
    );
    final image = await boundary.toImage();
    final pixels = (await image.toByteData())!;
    int brightness(Offset p) => pixels.getUint8((p.dy.round() * image.width + p.dx.round()) * 4);
    final result = {
      'hash': stateHash(board.doc),
      'mine': brightness(mine + const Offset(40, 100)),
      'theirs': brightness(theirs + const Offset(40, 100)),
      'paper': brightness(const Offset(450, 160)),
      'message': state.message,
    };
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$role.png').writeAsBytesSync(png.buffer.asUint8List());
    await tell('$role.json', jsonEncode(result));
    // Leaving early would disconnect the other window before it has finished.
    await until('the other is done', File('$dir/$other.json').existsSync);
  });
  tearDownAll(() async {
    await stdout.flush();
    exit(0);
  });
}
