// Phase 0 demo: the Q4, Q5, Q7, and pen spikes in one app. Not reviewed, not for release.
// The app's own Material needs a new package (material_ui), which is a Phase 1 decision.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:loro_crdt/loro_crdt.dart' show LoroSubscription;
import 'package:pen_spike/stroke.dart';
import 'package:q4_spike/find.dart';
import 'package:q4_spike/node.dart';
import 'package:q5_spike/board.dart' hide Element;
import 'package:q5_spike/board.dart' as q5 show Element;
import 'package:q7_spike/handshake.dart' show randomBytes;

import 'lan.dart';

const canvasKey = ValueKey('canvas');

/// The spike's 10 seconds also cover the wait for a person's approval, which may take 60 (ADR-002).
const _timing = Timing(prove: Duration(seconds: 70));

void main() => runApp(const Demo());

class Demo extends StatefulWidget {
  const Demo({super.key, this.network = true});

  /// False: stay on this computer, without discovery.
  final bool network;
  @override
  State<Demo> createState() => DemoState();
}

class DemoState extends State<Demo> {
  Node? node;
  LoroSubscription? _changes;
  String message = '';
  bool busy = false;
  final asking = <String>[];
  final address = TextEditingController(),
      pin = TextEditingController(),
      note = TextEditingController();
  StrokeBuilder? drawing;
  int? _pointer;
  final lan = Lan();

  @override
  void initState() {
    super.initState();
    if (!widget.network) return;
    lan.addListener(_refresh);
    lan.search().ignore();
  }

  void _refresh() => mounted ? setState(() {}) : null;

  @override
  void dispose() {
    lan.removeListener(_refresh);
    lan.stop().ignore();
    _changes?.unsubscribe();
    node?.dispose();
    drawing?.dispose();
    for (final c in [address, pin, note]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onEvent(Map<String, Object?> e) {
    log('$e');
    if (!mounted) return;
    setState(() {
      switch (e['event']) {
        case 'ask':
          asking.add(e['name']! as String);
        case 'refused':
          asking.clear();
        case 'hostLost':
          message = 'Connection to the host lost. Your copy of the board stays here.';
        case 'mismatch':
          message = 'The boards differ. This should never happen.';
      }
    });
  }

  /// Both start here. A joiner gets the real board key from the host.
  Future<void> _start(String name, List<int> key, Future<void> Function(Node) connect) async {
    setState(() {
      busy = true;
      message = key.isEmpty ? 'Waiting for the host to let you in…' : '';
    });
    final n = Node(
      name: name,
      addresses: widget.network ? await lanAddresses() : const ['127.0.0.1'],
      boardId: randomBytes(16),
      boardKey: key,
      timing: _timing,
      onEvent: _onEvent,
    );
    try {
      await connect(n);
      if (!mounted) return n.dispose();
      _changes = n.board.doc.subscribe((_) {
        if (mounted) setState(() {});
      });
      setState(() {
        node = n;
        message = '';
      });
    } catch (e) {
      log('failed: $e');
      n.dispose();
      if (mounted) setState(() => message = explain(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _host() => _start('Host', randomBytes(32), (n) async {
    await n.host();
    if (widget.network) await lan.advertise(n);
  }).ignore();

  void _join() {
    final uri = parseAddress(address.text);
    if (uri == null) return setState(() => message = 'The address looks like 127.0.0.1:50000.');
    _joinAny([uri]);
  }

  /// A found board can have several addresses, and some may lead nowhere.
  void _joinAny(List<Uri> uris) => _start('Guest', const [], (n) async {
    for (final uri in uris) {
      log('trying $uri');
      try {
        return await n.joinTyped(uri, pin.text.trim());
      } catch (e) {
        final unreachable = e is SocketException || '$e'.contains('timeout before connecting');
        if (!unreachable || uri == uris.last) rethrow;
        log('$uri: $e');
      }
    }
  }).ignore();

  void _decide(bool approve) => setState(() => node!.decide(asking.removeAt(0), approve));

  void _addNote() {
    if (note.text.trim().isEmpty) return;
    final n = node!.board.visible().where((e) => e.type == 'sticky').length;
    final at = 20.0 + n % 10 * 40;
    node!.edit(
      (b) => b.create('sticky', {
        'pos': [at, at],
        'size': [160, 100],
        'color': 0xFFFFF176,
      }, text: note.text.trim()),
    );
    note.clear();
  }

  // shortcut: no pressure and no Stylet here, the pen spike covers them; join the two in Phase 2.
  void _point(PointerEvent e) {
    if (e.pointer != _pointer) return;
    if (drawing!.points.length >= maxPoints) return;
    setState(() => drawing!.add((x: e.localPosition.dx, y: e.localPosition.dy, pressure: 0.5)));
  }

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    drawing = StrokeBuilder();
    _point(e);
  }

  void _up(PointerEvent e) {
    if (e.pointer != _pointer) return;
    final p = drawing!.finish();
    final x = p.map((s) => s.x), y = p.map((s) => s.y);
    final left = x.reduce(min), top = y.reduce(min);
    node!.edit(
      (b) => b.create('stroke', {
        'pos': [left, top],
        'size': [x.reduce(max) - left, y.reduce(max) - top],
        'points': pack([
          for (final s in p) ...[s.x - left, s.y - top],
        ]),
      }),
    );
    _cancel(e);
  }

  void _cancel(PointerEvent e) {
    if (e.pointer != _pointer) return;
    setState(() {
      drawing!.dispose();
      drawing = _pointer = null;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Nibroom demo',
    home: Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: node == null ? _startBar() : _boardBar(),
          ),
          if (message.isNotEmpty) Semantics(liveRegion: true, child: Text(message)),
          if (asking.isNotEmpty) _askBar(),
          Expanded(child: node == null ? _found() : _canvas()),
          if (widget.network)
            SizedBox(
              height: 90,
              child: ListView(reverse: true, children: [for (final l in lines.reversed) Text(l)]),
            ),
        ],
      ),
    ),
  );

  Widget _field(TextEditingController c, String label, void Function() submit) => SizedBox(
    width: 200,
    child: TextField(
      controller: c,
      decoration: InputDecoration(labelText: label),
      onSubmitted: (_) => submit(),
    ),
  );

  Widget _startBar() => Wrap(
    spacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ElevatedButton(onPressed: busy ? null : _host, child: const Text('Host a board')),
      const Text('or'),
      _field(address, 'Address', _join),
      _field(pin, 'PIN', _join),
      ElevatedButton(onPressed: busy ? null : _join, child: const Text('Join')),
    ],
  );

  Widget _found() => ListView(
    children: [
      if (widget.network) const Text('Boards on this network (type the PIN first):'),
      for (final f in lan.found.values)
        ListTile(
          title: Text('${f.title}, hosted by ${f.host}'),
          subtitle: Text(f.uris.join('  ')),
          onTap: busy || f.uris.isEmpty ? null : () => _joinAny(f.uris),
        ),
    ],
  );

  Widget _boardBar() {
    final n = node!;
    return Wrap(
      spacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (n.hosting)
          SelectableText(
            'Address ${n.addresses.map((a) => '$a:${Uri.parse(n.uri).port}').join(' or ')}  PIN ${n.pin}',
          ),
        if (!n.hosting && n.upstream != null) const Text('Connected to the host'),
        _field(note, 'Note', _addNote),
        ElevatedButton(onPressed: _addNote, child: const Text('Add note')),
      ],
    );
  }

  Widget _askBar() => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 12,
    children: [
      Text('${asking.first} wants to join'),
      ElevatedButton(onPressed: () => _decide(true), child: const Text('Let in')),
      TextButton(onPressed: () => _decide(false), child: const Text('Refuse')),
    ],
  );

  Widget _canvas() {
    final elements = node!.board.visible();
    return Listener(
      key: canvasKey,
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerMove: _point,
      onPointerUp: _up,
      onPointerCancel: _cancel,
      child: RepaintBoundary(
        child: ColoredBox(
          color: Colors.white,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final e in elements)
                  if (e.type == 'sticky')
                    Positioned(
                      left: e.pos[0],
                      top: e.pos[1],
                      width: e.size[0].abs(),
                      height: e.size[1].abs(),
                      child: ColoredBox(
                        color: Color(e.optional<int>('color') ?? 0xFFFFF176),
                        child: Padding(padding: const EdgeInsets.all(8), child: Text(e.text!)),
                      ),
                    ),
                CustomPaint(
                  painter: _Ink([
                    for (final e in elements)
                      if (e.points != null) _samples(e),
                    if (drawing != null) drawing!.points,
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // shortcut: ignores a changed size, because the demo can't resize; scale the points once it can.
  static List<Sample> _samples(q5.Element e) => [
    for (var i = 0; i + 1 < e.points!.length; i += 2)
      (x: e.pos[0] + e.points![i], y: e.pos[1] + e.points![i + 1], pressure: 0.5),
  ];
}

class _Ink extends CustomPainter {
  _Ink(this.strokes);
  final List<List<Sample>> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      drawInk(canvas, s, 0, s.length - 1);
    }
  }

  @override
  bool shouldRepaint(_Ink old) => true;
}
