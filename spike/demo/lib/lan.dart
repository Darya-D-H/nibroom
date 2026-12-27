// The local network: our addresses, mDNS (record from the Q4 design), and a log for both devices.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'package:q4_spike/node.dart';

const _type = '_nibroom._tcp';

final lines = <String>[];
final _clock = Stopwatch()..start();
final _file = File('${Directory.systemTemp.path}/nibroom-demo.log');

/// On the screen, and in a file to read after the test. The PIN and keys never go in here.
void log(String text) {
  final line = '${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s  $text';
  lines.add(line);
  if (lines.length > 200) lines.removeAt(0);
  try {
    _file.writeAsStringSync('${DateTime.now().toIso8601String()}  $line\n', mode: FileMode.append);
  } on FileSystemException {
    // The screen still has it.
  }
}

bool _private(String ip) => RegExp(r'^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)').hasMatch(ip);

/// Private IPv4 addresses, Wi-Fi first, at most three (Q4). Without one, only this computer.
Future<List<String>> lanAddresses() async {
  final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
  bool wifi(NetworkInterface i) => RegExp('^(wi-?fi|wlan)', caseSensitive: false).hasMatch(i.name);
  final out = [
    for (final i in [...all.where(wifi), ...all.where((i) => !wifi(i))])
      for (final a in i.addresses)
        if (_private(a.address)) a.address,
  ];
  log(
    'our addresses: ${[for (final i in all) '${i.name} ${i.addresses.map((a) => a.address).join(' ')}'].join(', ')}',
  );
  return out.isEmpty ? ['127.0.0.1'] : out.take(3).toList();
}

typedef Found = ({String title, String host, List<Uri> uris});

/// Anyone can advertise anything, so records that don't fit are ignored.
Found? parseRecord(Map<String, String> txt, List<String> addresses, int port) {
  String? text(String key, int bytes) {
    final v = txt[key];
    if (v == null || utf8.encode(v).length > bytes) return null;
    return v.replaceAll(
      RegExp('[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]'),
      '',
    );
  }

  final id = RegExp(r'^[\w-]{22}$');
  final title = text('t', 64), host = text('h', 32);
  if (txt['v'] != '1' || title == null || host == null || port < 1 || port > 65535) return null;
  if (!id.hasMatch(txt['b'] ?? '') || !id.hasMatch(txt['s'] ?? '')) return null;
  // mDNS can answer with an address that leads nowhere, such as a virtual network adapter's. So the
  // record also lists the host's own (`a`, not in the Q4 design yet), which are tried second.
  final own = (txt['a'] ?? '').split(',').where((a) => InternetAddress.tryParse(a) != null);
  return (
    title: title,
    host: host,
    uris: [
      for (final a in {...addresses.where(_private).take(8), ...own.where(_private).take(3)})
        Uri(scheme: 'ws', host: a, port: port),
    ],
  );
}

class Lan extends ChangeNotifier {
  final found = <String, Found>{};
  final _logged = <String>{};
  BonsoirDiscovery? _discovery;
  BonsoirBroadcast? _broadcast;

  Future<void> search() async {
    try {
      final d = _discovery = BonsoirDiscovery(type: _type, printLogs: false);
      await d.initialize();
      d.eventStream!.listen(_onEvent, onError: (Object e) => log('mDNS search failed: $e'));
      await d.start();
      log('mDNS: searching');
    } catch (e) {
      log('mDNS search failed: $e');
    }
  }

  void _onEvent(BonsoirDiscoveryEvent e) {
    final s = e.service;
    if (s == null) return log('mDNS: ${e.runtimeType}');
    final text =
        'mDNS: ${e.runtimeType} ${s.name} ${s.hostname} ${s.hostAddresses} port ${s.port} record ${s.attributes}';
    if (_logged.add(text)) log(text); // Windows repeats updates many times.
    switch (e) {
      case BonsoirDiscoveryServiceFoundEvent():
        _discovery!.serviceResolver.resolveService(s);
      case BonsoirDiscoveryServiceResolvedEvent() || BonsoirDiscoveryServiceUpdatedEvent():
        final f = parseRecord(s.attributes, s.hostAddresses, s.port);
        if (f != null && (found.length < 100 || found.containsKey(s.name))) {
          found[s.name] = f;
        }
      case BonsoirDiscoveryServiceLostEvent():
        found.remove(s.name);
      default:
    }
    notifyListeners();
  }

  Future<void> advertise(Node n) async {
    String id(List<int> b) => base64Url.encode(b).replaceAll('=', '');
    final session = [
      for (var i = 0; i < 32; i += 2) int.parse(n.session!.substring(i, i + 2), radix: 16),
    ];
    try {
      final b = _broadcast = BonsoirBroadcast(
        printLogs: false,
        service: BonsoirService(
          name: 'Nibroom ${n.session!.substring(0, 6)}',
          type: _type,
          port: Uri.parse(n.uri).port,
          attributes: {
            'v': '1',
            'b': id(n.boardId),
            's': id(session),
            't': 'Test board',
            'h': Platform.operatingSystem,
            'n': '1',
            'a': n.addresses.join(','),
          },
        ),
      );
      await b.initialize();
      b.eventStream!.listen(
        (e) => log('mDNS: ${e.runtimeType} ${e.service?.name}'),
        onError: (Object e) => log('mDNS advertising failed: $e'),
      );
      await b.start();
    } catch (e) {
      log('mDNS advertising failed: $e');
    }
  }

  Future<void> stop() async {
    await _broadcast?.stop();
    await _discovery?.stop();
  }
}
