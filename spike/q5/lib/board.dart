import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';

/// BREAK=remove or onecommit breaks a rule on purpose; the tests must notice.
final broken = Platform.environment['BREAK'];

const maxPoints = 5000, maxText = 10000, maxCoordinate = 1e7;
const shapes = {'rect', 'ellipse', 'diamond', 'triangle', 'line', 'arrow'};
const v1Types = {'stroke', 'sticky', 'text', 'image', ...shapes};

final _random = Random.secure();
String newId() => [
  for (var i = 0; i < 16; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();

/// Points as little-endian 32-bit floats: x, y, x, y, ...
Uint8List pack(List<num> xy) {
  final b = ByteData(xy.length * 4);
  for (final (i, v) in xy.indexed) {
    b.setFloat32(i * 4, v.toDouble(), Endian.little);
  }
  return b.buffer.asUint8List();
}

List<double>? unpack(Object? v) {
  if (v is! Uint8List || v.isEmpty || v.length % 8 != 0) return null;
  final b = ByteData.sublistView(v);
  final n = min(v.length ~/ 4, maxPoints * 2);
  final xy = [for (var i = 0; i < n; i++) b.getFloat32(i * 4, Endian.little)];
  return xy.every((x) => x.isFinite) ? xy : null;
}

List<double>? _pair(Object? v) =>
    v is List &&
        v.length == 2 &&
        v.every((n) => n is num && n.isFinite && n.abs() <= maxCoordinate)
    ? [for (final n in v) (n as num).toDouble()]
    : null;

/// An element that passed every check. This is what the canvas would draw.
class Element {
  Element(
    this.id,
    this.type,
    this.pos,
    this.size,
    this.fields, {
    this.known = true,
    this.text,
    this.points,
  });
  final String id, type;
  final List<double> pos, size;
  final Map<String, Object?> fields;

  /// False for a type from a newer version: drawn as a grey box.
  final bool known;
  final String? text;
  final List<double>? points;

  T? optional<T>(String key) => switch (fields[key]) {
    final T v => v,
    _ => null,
  };

  /// What a v0.2 app would show.
  String get author => optional<String>('author') ?? 'unknown author';

  Object toJson() => [id, type, pos, size, known, text, points, '$fields'];
}

class Board {
  Board(int peer, {this.types = v1Types}) {
    doc.peerId = '$peer';
    _undo = UndoManager(
      doc,
      mergeInterval: Duration.zero,
      excludeOriginPrefixes: ['new'],
    );
  }

  final doc = LoroDoc();
  final Set<String> types;
  late final UndoManager _undo;

  LoroMap get elements => doc.getMap('elements');
  LoroMovableList get order => doc.getMovableList('order');
  LoroMap raw(String id) => elements.get(id)! as LoroMap;
  LoroText textOf(String id) => raw(id).get('text')! as LoroText;

  // --- Writing. Only single fields; nothing is ever removed.

  String create(
    String type,
    Map<String, Object?> fields, {
    String? id,
    String text = '',
  }) {
    id ??= newId();
    final m = elements.setContainer(id, LoroMap());
    m['type'] = type;
    m['pos'] = [0, 0];
    m['size'] = [100, 100];
    fields.forEach(m.set);
    if (type == 'sticky' || type == 'text') {
      m.setContainer('text', LoroText()).insert(0, text);
    }
    order.push(id);
    if (broken != 'onecommit') {
      m['deleted'] = true;
      doc.commit(origin: 'new');
      m['deleted'] = false;
    }
    doc.commit();
    return id;
  }

  /// One undo step, however many elements.
  void set(Iterable<String> ids, Map<String, Object?> fields) {
    for (final id in ids) {
      fields.forEach(raw(id).set);
    }
    doc.commit();
  }

  void delete(String id) {
    if (broken == 'remove') {
      elements.delete(id);
      doc.commit();
    } else {
      set([id], {'deleted': true});
    }
  }

  void type(String id, int at, String s) {
    textOf(id).insert(at, s);
    doc.commit();
  }

  void erase(String id, int at, int n) {
    textOf(id).delete(at, n);
    doc.commit();
  }

  void toFront(String id) => _move(id, order.length - 1);
  void toBack(String id) => _move(id, 0);
  void forward(String id) => _step(id, 1);
  void backward(String id) => _step(id, -1);

  void _move(String id, int to) {
    order.move(order.toList().indexOf(id), to);
    doc.commit();
  }

  /// Past the next element that can be seen, not just the next entry.
  void _step(String id, int by) {
    final seen = visible().map((e) => e.id).toList();
    final next = seen.indexOf(id) + by;
    if (next < 0 || next >= seen.length) return;
    _move(id, order.toList().indexOf(seen[next]));
  }

  bool undo() => _undo.undo();
  bool redo() => _undo.redo();
  int get undoSteps => _undo.undoCount;
  void startTyping() => _undo.groupStart();
  void endTyping() => _undo.groupEnd();

  // --- Reading. Never trusts a value, never repairs the document.

  List<Element> visible() {
    final all = elements.toJson();
    final ids = <String>{
      for (final v in order.toList())
        if (v is String && all.containsKey(v)) v,
    };
    ids.addAll(all.keys.where((k) => !ids.contains(k)).toList()..sort());
    return [for (final id in ids) ?_read(id, all[id])];
  }

  Element? _read(String id, Object? v) {
    if (v is! Map<String, Object?> || v['deleted'] == true) return null;
    final type = v['type'], pos = _pair(v['pos']), size = _pair(v['size']);
    if (type is! String || pos == null || size == null) return null;
    if (!types.contains(type)) {
      return Element(id, type, pos, size, v, known: false);
    }
    List<double>? points;
    if (type == 'stroke') {
      points = unpack(v['points']);
      if (points == null) return null;
    }
    String? text;
    if (type == 'sticky' || type == 'text') {
      final t = raw(id).get('text');
      text = t is LoroText ? '$t' : '';
      if (text.length > maxText) text = text.substring(0, maxText);
    }
    return Element(id, type, pos, size, v, text: text, points: points);
  }

  List<String> selected(Iterable<String> ids) {
    final seen = {for (final e in visible()) e.id};
    return [...ids.where(seen.contains)];
  }

  // --- Sync

  VersionVector get version => doc.oplogVersion;
  Uint8List updates([VersionVector? since]) => doc.exportUpdates(from: since);
  void apply(Uint8List update) => doc.import(update);

  /// The complete state, including hidden elements. Equal boards, equal text.
  String state() => jsonEncode([_plain(doc.toJson()), visible()]);

  // --- Neutral JSON

  Map<String, Object?> exportJson() => {
    'schema': 1,
    'elements': [
      for (final e in visible())
        {
          'id': e.id,
          ...e.fields.map((k, v) => MapEntry(k, _plain(v))),
          if (e.points != null) 'points': e.points,
        },
    ],
  };

  void importJson(Map<String, Object?> json) {
    for (final e in (json['elements']! as List).cast<Map<String, Object?>>()) {
      final f = {...e}
        ..remove('id')
        ..remove('type')
        ..remove('text')
        ..remove('deleted');
      create(
        e['type']! as String,
        {
          for (final MapEntry(:key, :value) in f.entries)
            key: key == 'points'
                ? pack((value! as List).cast())
                : value is Map && value.length == 1 && value['base64'] is String
                ? base64.decode(value['base64']! as String)
                : value,
        },
        id: e['id']! as String,
        text: e['text'] as String? ?? '',
      );
    }
  }

  /// JSON has no bytes, NaN, or infinity.
  static Object? _plain(Object? v) => switch (v) {
    final Uint8List b => {'base64': base64.encode(b)},
    final double d when !d.isFinite => null,
    final List<Object?> l => [for (final x in l) _plain(x)],
    final Map<String, Object?> m => m.map((k, x) => MapEntry(k, _plain(x))),
    _ => v,
  };
}
