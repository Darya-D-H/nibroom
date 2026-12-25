/// Ordinary edits with undo in one isolate. yrs-dart sometimes crashes the process here.
/// Arguments: library, dispose or gc, seeds.
import 'dart:io';
import 'package:q1_spike/board.dart';
import '../test/board_test.dart' as t;
Future<void> main(List<String> a) async {
  await loadLibrary(a[0]);
  var order = 0;
  for (var s = 0; s < int.parse(a[2]); s++) {
    final made = <Board>[];
    Board make(int c, {bool roots = true}) { final b = libraries[a[0]]!(c, roots: roots); made.add(b); return b; }
    try {
      final (ups, end) = await t.session(make, s, undo: true);
      final late = make(9); ups.forEach(late.apply);
      if (late.json() != end.json()) order++;
    } catch (e) { order++; }
    if (a[1] == 'dispose') { for (final b in made) { if (b is YrsBoard) b.freeUndo(); } }
  }
  print('${a[0]} ${a[1]}: finished, $order of ${a[2]} differ with updates in order');
  exit(0);
}
