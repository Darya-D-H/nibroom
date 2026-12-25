import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_crdt/dart_crdt.dart' as dc;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:loro_crdt/loro_crdt.dart' as l;
import 'package:yjs_dart/yjs_dart.dart' as y;
import 'package:yrs/yrs.dart' as r;

/// The CRDT calls the tests need. Text positions are UTF-16, as in Flutter.
abstract class Board {
  Board(this.client);
  final int client;

  void registerRoots() {
    root('map', 'elements');
    root('array', 'order');
  }

  Object root(String kind, String name);
  void rootInsert(String kind, String name, String value);
  String rootText(String name);

  void put(String id, Map<String, Object?> fields, {String? text});
  void putNestedPoints(String id, List<num> points);
  void set(String id, String key, Object value);
  void type(String id, int at, String s);
  void erase(String id, int at, int n);
  void remove(String id);
  void order(int at, String id);
  String text(String id);
  Map<String, Object?> elements();
  List<Object?> orderList();

  void rawSet(String key, Object? value);
  Object? rawGet(String key);

  void tx(void Function() f);
  Uint8List sv();
  Uint8List diff([Uint8List? since]);
  void apply(Uint8List update);
  void onUpdate(void Function(Uint8List) f);

  void startUndo({bool trackRemote = false});
  bool undo();
  bool redo();

  Uint8List presence(Map<String, Object?>? state);
  void applyPresence(Uint8List update);
  Map<int, Object?> presences();
  void close();

  /// Lets update events that arrive later be delivered.
  Future<void> pump() async {}

  /// The update made by [f] alone.
  Uint8List edit(void Function() f) {
    final before = sv();
    f();
    return diff(before);
  }

  String json() {
    final e = elements();
    return jsonEncode({
      'elements': {for (final k in e.keys.toList()..sort()) k: _sorted(e[k])},
      'order': orderList(),
    });
  }

  static int pointsAsNestedArray(Make make, List<num> points) =>
      (make(1)..putNestedPoints('p', points)).diff().length;

  static Object? _sorted(Object? v) => v is Map
      ? {for (final k in v.keys.cast<String>().toList()..sort()) k: v[k]}
      : v;
}

typedef Make = Board Function(int client, {bool roots});

final libraries = <String, Make>{
  'yjs_dart': YjsBoard.make,
  'dart_crdt': DcBoard.make,
  'loro': LoroBoard.make,
  'yrs': YrsBoard.make,
};

/// yrs-dart loads its own library, built with cargo from the pinned commit.
Future<void> loadLibrary(String library) async {
  if (library == 'yrs') {
    await r.RustLib.init(
        externalLibrary: ExternalLibrary.open(
            File(Platform.environment['YRS_LIB'] ?? 'build/yrs_bindings.dll').absolute.path));
  }
}

class YjsBoard extends Board {
  YjsBoard(super.client) : doc = y.Doc(y.DocOpts(clientID: client));
  static Board make(int client, {bool roots = true}) {
    final b = YjsBoard(client);
    if (roots) b.registerRoots();
    return b;
  }

  final y.Doc doc;
  y.UndoManager? _undo;
  y.Awareness? _awareness;

  y.YMap<Object?> get _elements => doc.getMap<Object?>('elements')!;
  y.YArray<Object?> get _order => doc.getArray<Object?>('order')!;
  y.YMap<dynamic> _el(String id) => _elements.get(id)! as y.YMap<dynamic>;
  y.YText _text(String id) => _el(id).get('text')! as y.YText;

  @override
  Object root(String kind, String name) => switch (kind) {
        'map' => doc.getMap<Object?>(name)!,
        'array' => doc.getArray<Object?>(name)!,
        _ => doc.getText(name)!,
      };
  @override
  void rootInsert(String kind, String name, String value) {
    final r = root(kind, name);
    if (r is y.YText) r.insert(0, value);
    if (r is y.YArray<Object?>) r.push([value]);
  }

  @override
  String rootText(String name) => doc.getText(name)!.toString();

  @override
  void put(String id, Map<String, Object?> fields, {String? text}) => tx(() {
        final m = y.YMap<Object?>();
        _elements.set(id, m);
        fields.forEach(m.set);
        if (text != null) {
          final t = y.YText();
          m.set('text', t);
          t.insert(0, text);
        }
      });
  @override
  void putNestedPoints(String id, List<num> points) => tx(() {
        final m = y.YMap<Object?>();
        _elements.set(id, m);
        final a = y.YArray<Object?>();
        m.set('points', a);
        a.push(points);
      });
  @override
  void set(String id, String key, Object value) => tx(() => _el(id).set(key, value));
  @override
  void type(String id, int at, String s) => tx(() => _text(id).insert(at, s));
  @override
  void erase(String id, int at, int n) => tx(() => _text(id).delete(at, n));
  @override
  void remove(String id) => tx(() => _elements.delete(id));
  @override
  void order(int at, String id) => tx(() => _order.insert(at, [id]));
  @override
  String text(String id) => _text(id).toString();
  @override
  Map<String, Object?> elements() => {
        for (final k in _elements.keys)
          k: switch (_elements.get(k)) {
            final y.YMap<dynamic> m => {
                for (final f in m.keys)
                  f: switch (m.get(f)) {
                    final y.YText t => t.toString(),
                    final y.YArray<dynamic> a => a.toArray(),
                    final v => v,
                  }
              },
            final v => '$v',
          }
      };
  @override
  List<Object?> orderList() => _order.toArray();

  @override
  void rawSet(String key, Object? value) => _elements.set(key, value);
  @override
  Object? rawGet(String key) => _elements.get(key);
  @override
  void tx(void Function() f) => doc.transact((_) => f(), 'local');
  @override
  Uint8List sv() => y.encodeStateVector(doc);
  @override
  Uint8List diff([Uint8List? since]) => y.encodeStateAsUpdate(doc, since);
  @override
  void apply(Uint8List update) => y.applyUpdate(doc, update, 'remote');
  @override
  void onUpdate(void Function(Uint8List) f) => doc.on(
      'update', (dynamic u, dynamic _, dynamic __, dynamic ___) => f(u as Uint8List));

  @override
  void startUndo({bool trackRemote = false}) =>
      _undo = y.UndoManager([_elements, _order], y.UndoManagerOpts(
        captureTimeout: 0,
        trackedOrigins: {'local', if (trackRemote) 'remote'},
      ));
  @override
  bool undo() => _undo!.undo() != null;
  @override
  bool redo() => _undo!.redo() != null;

  @override
  Uint8List presence(Map<String, Object?>? state) {
    final a = _awareness ??= y.Awareness(doc);
    a.setLocalState(state);
    return y.encodeAwarenessUpdate(a, [client]);
  }

  @override
  void applyPresence(Uint8List update) =>
      y.applyAwarenessUpdate(_awareness ??= y.Awareness(doc), update, 'remote');
  @override
  Map<int, Object?> presences() => {..._awareness!.states};
  @override
  void close() => _awareness?.destroy();
}

class DcBoard extends Board {
  DcBoard(super.client) : doc = dc.Doc(clientId: dc.ClientId(client));
  static Board make(int client, {bool roots = true}) {
    final b = DcBoard(client);
    if (roots) b.registerRoots();
    return b;
  }

  final dc.Doc doc;
  dc.UndoManager? _undo;
  dc.Awareness? _awareness;

  dc.SharedType get _elements => doc.getMap('elements');
  dc.SharedType get _order => doc.getArray('order');
  dc.SharedType _text(String id) =>
      (_elements.getAttr(id)! as dc.SharedType).getAttr('text')! as dc.SharedType;
  // dart_crdt counts whole characters; Flutter counts UTF-16 units.
  int _runes(String s, int at) => s.substring(0, at).runes.length;

  @override
  Object root(String kind, String name) => switch (kind) {
        'map' => doc.getMap(name),
        'array' => doc.getArray(name),
        _ => doc.getText(name),
      };
  @override
  void rootInsert(String kind, String name, String value) {
    final r = root(kind, name) as dc.SharedType;
    kind == 'text' ? r.insertText(0, value) : r.push(value);
  }

  @override
  String rootText(String name) => doc.getText(name).toPlainText();

  @override
  void put(String id, Map<String, Object?> fields, {String? text}) => tx(() {
        final m = dc.SharedType(kind: dc.SharedTypeKind.map);
        _elements.setAttr(id, m);
        fields.forEach(m.setAttr);
        if (text != null) {
          final t = dc.SharedType(kind: dc.SharedTypeKind.text);
          m.setAttr('text', t);
          t.insertText(0, text);
        }
      });
  @override
  void putNestedPoints(String id, List<num> points) => tx(() {
        final m = dc.SharedType(kind: dc.SharedTypeKind.map);
        _elements.setAttr(id, m);
        final a = dc.SharedType(kind: dc.SharedTypeKind.array);
        m.setAttr('points', a);
        a.insertAll(0, points);
      });
  @override
  void set(String id, String key, Object value) =>
      tx(() => (_elements.getAttr(id)! as dc.SharedType).setAttr(key, value));
  @override
  void type(String id, int at, String s) => tx(() {
        final t = _text(id);
        t.insertText(_runes(t.toPlainText(), at), s);
      });
  @override
  void erase(String id, int at, int n) => tx(() {
        final t = _text(id), s = t.toPlainText();
        final from = _runes(s, at);
        t.deleteText(from, _runes(s, at + n) - from);
      });
  @override
  void remove(String id) => tx(() => _elements.deleteAttr(id));
  @override
  void order(int at, String id) => tx(() => _order.insert(at, id));
  @override
  String text(String id) => _text(id).toPlainText();
  @override
  Map<String, Object?> elements() => {
        for (final e in _elements.getAttrs().entries)
          e.key: switch (e.value) {
            final dc.SharedType m when m.kind == dc.SharedTypeKind.map => {
                for (final f in m.getAttrs().entries)
                  f.key: switch (f.value) {
                    final dc.SharedType t when t.kind == dc.SharedTypeKind.text =>
                      t.toPlainText(),
                    final dc.SharedType a => a.toArray(),
                    final v => v,
                  }
              },
            final v => '$v',
          }
      };
  @override
  List<Object?> orderList() => _order.toArray();

  @override
  void rawSet(String key, Object? value) => _elements.setAttr(key, value);
  @override
  Object? rawGet(String key) => _elements.getAttr(key);
  @override
  void tx(void Function() f) => doc.transact((_) => f(), origin: 'local');
  @override
  Uint8List sv() => dc.encodeDocumentStateVector(doc);
  @override
  Uint8List diff([Uint8List? since]) => dc.encodeStateAsUpdate(doc, since);
  @override
  void apply(Uint8List update) => dc.applyUpdate(doc, update, origin: 'remote');
  // dart_crdt announces only updates it receives, never local edits.
  @override
  void onUpdate(void Function(Uint8List) f) {
    var last = sv();
    doc.afterTransaction.add((t) {
      if (t.insertSet.isEmpty && t.deleteSet.isEmpty) return;
      final u = diff(last);
      last = sv();
      f(u);
    });
  }

  @override
  void startUndo({bool trackRemote = false}) => _undo = dc.UndoManager(
        // Undo limited to the two roots misses edits inside an element.
        Platform.environment['SCOPE'] == 'roots' ? [_elements, _order] : doc,
        captureTimeout: Duration.zero,
        trackedOrigins: {'local', if (trackRemote) 'remote'},
      );
  @override
  bool undo() => _undo!.undo() != null;
  @override
  bool redo() => _undo!.redo() != null;

  dc.Awareness get _aw =>
      _awareness ??= dc.Awareness(localClientId: dc.ClientId(client));
  @override
  Uint8List presence(Map<String, Object?>? state) => state == null
      ? _aw.removeAwarenessStates([dc.ClientId(client)])
      : _aw.setLocalState(state);
  @override
  void applyPresence(Uint8List update) => _aw.applyAwarenessUpdate(update);
  @override
  Map<int, Object?> presences() => {
        for (final e in _aw.states.entries) e.key.value: e.value.toObject(),
      };
  @override
  void close() {}
}

class LoroBoard extends Board {
  LoroBoard(super.client) {
    doc.peerId = '$client';
  }
  static Board make(int client, {bool roots = true}) => LoroBoard(client);

  final doc = l.LoroDoc();
  void Function(Uint8List)? _listener;
  l.UndoManager? _undo;
  l.EphemeralStore? _store;

  l.LoroMap get _elements => doc.getMap('elements');
  l.LoroMovableList get _order => doc.getMovableList('order');
  l.LoroMap _el(String id) => _elements.get(id)! as l.LoroMap;
  l.LoroText _text(String id) => _el(id).get('text')! as l.LoroText;

  @override
  Object root(String kind, String name) => switch (kind) {
        'map' => doc.getMap(name),
        'array' => doc.getMovableList(name),
        _ => doc.getText(name),
      };
  @override
  void rootInsert(String kind, String name, String value) {
    final c = root(kind, name);
    if (c is l.LoroText) c.insert(0, value);
    if (c is l.LoroMovableList) c.push(value);
    doc.commit();
  }

  @override
  String rootText(String name) => doc.getText(name).toString();

  @override
  void put(String id, Map<String, Object?> fields, {String? text}) => tx(() {
        final m = _elements.setContainer(id, l.LoroMap());
        fields.forEach(m.set);
        if (text != null) m.setContainer('text', l.LoroText()).insert(0, text);
      });
  @override
  void putNestedPoints(String id, List<num> points) => tx(() {
        final a = _elements.setContainer(id, l.LoroMap()).setContainer('points', l.LoroList());
        points.forEach(a.push);
      });
  @override
  void set(String id, String key, Object value) => tx(() => _el(id).set(key, value));
  @override
  void type(String id, int at, String s) => tx(() => _text(id).insert(at, s));
  @override
  void erase(String id, int at, int n) => tx(() => _text(id).delete(at, n));
  @override
  void remove(String id) => tx(() => _elements.delete(id));
  @override
  void order(int at, String id) => tx(() => _order.insert(at, id));
  @override
  String text(String id) => _text(id).toString();
  @override
  Map<String, Object?> elements() => _elements.toJson();
  @override
  List<Object?> orderList() => _order.toJson();
  @override
  void rawSet(String key, Object? value) => tx(() => _elements.set(key, value));
  @override
  Object? rawGet(String key) => _elements.get(key);

  var _depth = 0;
  @override
  void tx(void Function() f) {
    _depth++;
    f();
    if (--_depth == 0) doc.commit();
  }

  @override
  Uint8List sv() => l.VersionEncoding.encodeVersion(doc.oplogVersion);
  @override
  Uint8List diff([Uint8List? since]) =>
      doc.exportUpdates(from: since == null ? null : l.VersionEncoding.decodeVersion(since));
  @override
  void apply(Uint8List update) {
    if (doc.import(update).success.isNotEmpty) _listener?.call(update);
  }

  @override
  void onUpdate(void Function(Uint8List) f) {
    _listener = f;
    doc.subscribeLocalUpdates(f);
  }

  @override
  void startUndo({bool trackRemote = false}) =>
      _undo = l.UndoManager(doc, mergeInterval: Duration.zero);
  @override
  bool undo() => _undo!.undo();
  @override
  bool redo() => _undo!.redo();

  l.EphemeralStore get store => _store ??= l.EphemeralStore();
  @override
  Uint8List presence(Map<String, Object?>? state) {
    state == null ? store.delete('$client') : store.set('$client', state);
    return store.encode('$client');
  }

  @override
  void applyPresence(Uint8List update) => store.apply(update);
  @override
  Map<int, Object?> presences() =>
      {for (final e in store.getAllStates().entries) int.parse(e.key): e.value};
  @override
  void close() {}
}

/// yrs-dart has no transactions, plain list values, or presence.
class YrsBoard extends Board {
  YrsBoard(super.client);
  static Board make(int client, {bool roots = true}) {
    final b = YrsBoard(client);
    if (roots) b.registerRoots();
    return b;
  }

  final doc = r.YrsDoc.newEmpty();
  r.YUndoManager? _undo;

  r.YrsMap get _elements => doc.getMap(name: 'elements');
  r.YrsArray get _order => doc.getArray(name: 'order');
  r.YrsMap _el(String id) => _elements.get(id)! as r.YrsMap;
  r.YrsText _text(String id) => _el(id).get('text')! as r.YrsText;

  @override
  Object root(String kind, String name) => switch (kind) {
        'map' => doc.getMap(name: name),
        'array' => doc.getArray(name: name),
        _ => doc.getText(name: name),
      };
  @override
  void rootInsert(String kind, String name, String value) {
    final c = root(kind, name);
    if (c is r.YrsText) c.insert(index: 0, chunk: value);
    if (c is r.YrsArray) c.pushValue(value);
  }

  @override
  String rootText(String name) => doc.getText(name: name).value();

  /// Lists are stored as nested arrays, because the binding rejects list values.
  static void _set(r.YrsMap m, String key, Object? value) {
    if (value is List) {
      value.forEach(m.setArray(key: key).pushValue);
    } else {
      m.set(key, value);
    }
  }

  @override
  void put(String id, Map<String, Object?> fields, {String? text}) => tx(() {
        final m = _elements.setMap(key: id);
        fields.forEach((k, v) => _set(m, k, v));
        if (text != null) m.setText(key: 'text').insert(index: 0, chunk: text);
      });
  @override
  void putNestedPoints(String id, List<num> points) =>
      tx(() => _set(_elements.setMap(key: id), 'points', points));
  @override
  void set(String id, String key, Object value) => tx(() => _set(_el(id), key, value));
  @override
  void type(String id, int at, String s) => tx(() => _text(id).insert(index: at, chunk: s));
  @override
  void erase(String id, int at, int n) => tx(() => _text(id).remove(index: at, length: n));
  @override
  void remove(String id) => tx(() => _elements.delete(key: id));
  @override
  void order(int at, String id) => tx(() => _order.insertValue(at, id));
  @override
  String text(String id) => _text(id).value();
  @override
  Map<String, Object?> elements() => jsonDecode(_elements.json()) as Map<String, Object?>;
  @override
  List<Object?> orderList() => jsonDecode(_order.json()) as List<Object?>;
  @override
  void rawSet(String key, Object? value) => _set(_elements, key, value);
  @override
  Object? rawGet(String key) => switch (_elements.get(key)) {
        final r.YrsArray a => jsonDecode(a.json()),
        final r.YrsMap m => jsonDecode(m.json()),
        final v => v,
      };

  /// Groups edits into one undo step. Each edit is still its own update.
  var _depth = 0;
  @override
  void tx(void Function() f) {
    final group = _depth++ == 0 ? _undo?.beginCancelableCapture() : null;
    f();
    _depth--;
    if (group != null) _undo!.finishCancelableCapture(group);
  }

  @override
  Uint8List sv() => doc.getStateVector();
  @override
  Uint8List diff([Uint8List? since]) => doc.encodeStateAsUpdate(stateVector: since);
  @override
  void apply(Uint8List update) => doc.applyUpdate(update: update);
  @override
  void onUpdate(void Function(Uint8List) f) => doc.updates.listen(f);
  @override
  Future<void> pump() => Future.delayed(Duration.zero);

  @override
  void startUndo({bool trackRemote = false}) =>
      _undo = r.YUndoManager(doc, scope: [_elements, _order], captureTimeout: Duration.zero);
  @override
  bool undo() => _undo!.undo();
  void freeUndo() => _undo?.dispose();
  @override
  bool redo() => _undo!.redo();

  @override
  Uint8List presence(Map<String, Object?>? state) => throw UnsupportedError('no awareness');
  @override
  void applyPresence(Uint8List update) => throw UnsupportedError('no awareness');
  @override
  Map<int, Object?> presences() => throw UnsupportedError('no awareness');
  @override
  void close() {}
}
