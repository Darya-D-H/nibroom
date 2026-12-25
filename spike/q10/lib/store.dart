// Spike code for docs/design/Q10-persistence.md: not reviewed, not for release.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q5_spike/board.dart';
import 'package:q7_spike/handshake.dart' show keyIdOf, randomBytes;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// BREAK=<rule> breaks a rule on purpose; the tests must notice.
final broken = Platform.environment['BREAK'];

const partSize = 512 * 1024;
const tooLargeToSync = 'This board is too large to sync on this device';

class StoreException implements Exception {
  StoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The last attempts to open this board probably crashed.
class CrashedLastTime extends StoreException {
  CrashedLastTime(this.attempts)
    : super('This board did not open last time ($attempts)');
  final int attempts;
}

class Limits {
  const Limits({
    this.warn = 50 << 20,
    this.stopAdding = 100 << 20,
    this.stopSync = 200 << 20,
    this.minTail = 1 << 20,
  });
  final int warn, stopAdding, stopSync, minTail;
}

/// Never from storage: with a reused id, a lost save makes boards differ.
int freshPeer([Store? device]) => broken == 'peer' && device != null
    ? device.hashCode
    : Random.secure().nextInt(1 << 32) << 30 | _low();
int _low() => Random.secure().nextInt(1 << 30);

List<Uint8List> split(Uint8List data) => [
  for (var i = 0; i < data.length; i += partSize)
    Uint8List.sublistView(data, i, min(i + partSize, data.length)),
];

Uint8List join(Iterable<Object?> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p! as Uint8List);
  }
  return b.takeBytes();
}

class Store {
  Store._(this.db, this.limits);
  final Database db;
  final Limits limits;

  static Future<Store> open(
    String path, {
    Limits limits = const Limits(),
  }) async => Store._(
    await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        // Without this, sqflite resets the version and opens the newer file.
        onDowngrade: (_, _, _) => throw StoreException('Please update Nibroom'),
        singleInstance: false,
        onConfigure: (db) async {
          for (final p in [
            'locking_mode=EXCLUSIVE',
            'journal_mode=WAL',
            'synchronous=FULL',
            'foreign_keys=ON',
          ]) {
            await db.rawQuery('PRAGMA $p');
          }
        },
        onCreate: (db, _) async {
          for (final sql in _schema) {
            await db.execute(sql);
          }
        },
      ),
    ),
    limits,
  );

  static const _schema = [
    '''CREATE TABLE boards (
      board_id BLOB PRIMARY KEY CHECK (length(board_id) = 16),
      title TEXT NOT NULL, board_key BLOB NOT NULL, key_id BLOB NOT NULL,
      opened_at INTEGER NOT NULL, opening INTEGER NOT NULL DEFAULT 0,
      last_seq INTEGER NOT NULL DEFAULT 0)''',
    '''CREATE TABLE updates (
      board_id BLOB NOT NULL REFERENCES boards ON DELETE CASCADE,
      seq INTEGER NOT NULL, part INTEGER NOT NULL, ops TEXT NOT NULL,
      data BLOB NOT NULL, PRIMARY KEY (board_id, seq, part))''',
    '''CREATE TABLE snapshots (
      board_id BLOB NOT NULL REFERENCES boards ON DELETE CASCADE,
      number INTEGER NOT NULL, part INTEGER NOT NULL, upto INTEGER NOT NULL,
      data BLOB NOT NULL, PRIMARY KEY (board_id, number, part))''',
  ];

  Future<void> close() => db.close();

  /// A new board, or [from] under its own new or imported [id].
  Future<OpenBoard> create({
    String title = '',
    Uint8List? id,
    Board? from,
  }) async {
    id ??= randomBytes(16);
    final key = randomBytes(32);
    await db.insert('boards', {
      'board_id': id,
      'title': title,
      'board_key': key,
      'key_id': Uint8List.fromList(await keyIdOf(key)),
      'opened_at': DateTime.now().millisecondsSinceEpoch,
    });
    final b = OpenBoard._(this, id, from ?? Board(freshPeer(this)));
    await b.save();
    return b;
  }

  Future<void> delete(Uint8List id) =>
      db.delete('boards', where: 'board_id = ?', whereArgs: [id]);

  Future<Map<String, Object?>?> row(Uint8List id) async => (await db.query(
    'boards',
    where: 'board_id = ?',
    whereArgs: [id],
  )).firstOrNull;

  Future<OpenBoard> load(Uint8List id) async {
    final attempts = (await row(id))!['opening']! as int;
    if (attempts > 0) throw CrashedLastTime(attempts);
    return _load(id);
  }

  /// After a crash: a separate copy that leaves out the last 10 updates, then
  /// 100, and so on. When none are left, it uses the older snapshot.
  Future<OpenBoard> loadEarlier(Uint8List id) async {
    final attempts = (await row(id))!['opening']! as int;
    final b = await _load(id, skip: pow(10, attempts).toInt());
    b.board.visible();
    final copy = (await b.saveCopy()).board;
    await b.drawn(); // The damaged original stays, and is asked about again.
    await db.rawUpdate('UPDATE boards SET opening = ? WHERE board_id = ?', [
      attempts,
      id,
    ]);
    return copy;
  }

  Future<OpenBoard> _load(Uint8List id, {int skip = 0}) async {
    await db.rawUpdate(
      'UPDATE boards SET opening = opening + 1 WHERE board_id = ?',
      [id],
    );
    final b = OpenBoard._(this, id, Board(freshPeer(this)));
    final numbers = await db.rawQuery(
      'SELECT number, upto, MAX(part) parts FROM snapshots WHERE board_id = ? '
      'GROUP BY number ORDER BY number DESC',
      [id],
    );
    final last = (await row(id))!['last_seq']! as int;
    for (final n in numbers) {
      final older = n != numbers.last;
      if (skip > last - (n['upto']! as int) && older) continue;
      final data = join(
        (await db.rawQuery(
          'SELECT data FROM snapshots WHERE board_id = ? AND number = ? '
          'ORDER BY part',
          [id, n['number']],
        )).map((r) => r['data']),
      );
      try {
        b.board = Board(freshPeer(this))..apply(data);
        b
          .._number = n['number']! as int
          .._upto = n['upto']! as int
          .._base = data.length;
        break;
      } on LoroException {
        b.board = Board(freshPeer(this));
        b.damagedSnapshots++;
      }
    }
    final rows = await db.rawQuery(
      'SELECT seq, data FROM updates WHERE board_id = ? AND seq > ? '
      'AND seq <= ? ORDER BY seq, part',
      [id, b._upto, last - skip],
    );
    for (var i = 0; i < rows.length;) {
      final seq = rows[i]['seq'];
      final parts = <Object?>[];
      for (; i < rows.length && rows[i]['seq'] == seq; i++) {
        parts.add(rows[i]['data']);
      }
      final data = join(parts);
      b._tail += data.length;
      try {
        b.board.apply(data);
      } on LoroException {
        b.damagedUpdates++; // Skipped, and the row is kept.
      }
    }
    b._saved = b.board.version;
    return b;
  }
}

enum Size { ok, large, full, tooLarge }

class OpenBoard {
  OpenBoard._(this.store, this.id, this.board);
  final Store store;
  final Uint8List id;
  Board board;
  int damagedSnapshots = 0, damagedUpdates = 0;

  /// The last verified snapshot: this board was loaded from it, or wrote it
  /// and read it back.
  int _number = 0, _upto = 0;
  int _base = 0, _tail = 0;
  VersionVector _saved = VersionVector.empty();
  Future<void> _running = Future.value();
  Future<void>? _next;

  Database get _db => store.db;
  int get bytes => _base + _tail;

  /// The first drawing worked.
  Future<void> drawn() =>
      _db.rawUpdate('UPDATE boards SET opening = 0 WHERE board_id = ?', [id]);

  // --- Limits

  Size get size => switch (bytes) {
    final n when n >= store.limits.stopSync => Size.tooLarge,
    final n when n >= store.limits.stopAdding => Size.full,
    final n when n >= store.limits.warn => Size.large,
    _ => Size.ok,
  };

  /// What the app shows, always with a "Save a copy" button.
  String? get message => switch (size) {
    Size.ok => null,
    Size.large => 'This board is getting large',
    Size.full => 'This board is full',
    Size.tooLarge => tooLargeToSync,
  };

  String add(String type, Map<String, Object?> fields, {String? id}) {
    if (size.index >= Size.full.index) throw StoreException(message!);
    return board.create(type, fields, id: id);
  }

  // --- Saving

  /// Saves every edit since the last save. Edits made during a write go into
  /// the next one together. After an error, the next call tries them again.
  Future<void> save() => _next ??= _running.catchError((_) {}).then((_) {
    _next = null;
    return _running = _write();
  });

  Future<void> _write() async {
    final version = board.version;
    // Only the end of each range: Loro never applies an edit after a gap.
    final ops = {
      for (final e in version.entries)
        if (e.value > (_saved[e.key] ?? 0)) e.key: e.value,
    };
    if (ops.isEmpty) return;
    final data = board.updates(_saved);
    await _db.transaction((t) async {
      // Two statements: RETURNING needs a newer SQLite than old Androids have.
      await t.rawUpdate(
        'UPDATE boards SET last_seq = last_seq + 1 WHERE board_id = ?',
        [id],
      );
      final sql = broken == 'seq'
          ? 'SELECT COALESCE(MAX(seq), 0) + 1 n FROM updates WHERE board_id = ?'
          : 'SELECT last_seq n FROM boards WHERE board_id = ?';
      final seq = (await t.rawQuery(sql, [id])).single['n']! as num;
      for (final (part, d) in split(data).indexed) {
        await t.insert('updates', {
          'board_id': id,
          'seq': seq,
          'part': part,
          'ops': jsonEncode(ops),
          'data': d,
        });
      }
    });
    _saved = version;
    _tail += data.length;
  }

  /// An update from someone else. Import, read, and only then save.
  /// False: something it depends on is missing, so sync again.
  Future<bool> receive(Uint8List update) async {
    if (bytes + update.length > store.limits.stopSync) {
      throw StoreException(tooLargeToSync);
    }
    final status = board.doc.import(update); // LoroException: disconnect.
    board.visible();
    await save();
    return status.pending == null;
  }

  // --- Compaction

  /// Update numbers since the last snapshot that are missing ([holes]) or
  /// whose edits the open board doesn't have ([uncovered]).
  Future<({List<int> holes, List<int> uncovered, int last})> gaps() async {
    final version = board.version;
    final last = (await store.row(id))!['last_seq']! as int;
    final ops = {
      for (final r in await _db.rawQuery(
        'SELECT seq, ops FROM updates WHERE board_id = ? AND seq > ? '
        'AND part = 0',
        [id, _upto],
      ))
        r['seq']! as int: r['ops']! as String,
    };
    final holes = <int>[], uncovered = <int>[];
    for (var seq = _upto + 1; seq <= last; seq++) {
      final text = ops[seq];
      if (text == null) {
        holes.add(seq);
      } else if (!_covered(text, version)) {
        uncovered.add(seq);
      }
    }
    return (holes: holes, uncovered: uncovered, last: last);
  }

  static bool _covered(String ops, VersionVector version) {
    try {
      return (jsonDecode(ops) as Map<String, Object?>).entries.every(
        (e) => (version[e.key] ?? 0) >= (e.value! as int),
      );
    } on Object {
      return false; // Damaged accounting: treat its edits as missing.
    }
  }

  bool get wantsCompaction => _tail > max(store.limits.minTail, _base ~/ 4);

  /// Merges updates up to the first gap into a new snapshot. [synced]: right
  /// after a complete sync, which may close a hole. False if it had to wait.
  Future<bool> compact({bool synced = false}) async {
    await save();
    final g = await gaps();
    final first = [
      ...g.uncovered,
      if (!(synced && g.uncovered.isEmpty)) ...g.holes,
    ].fold<int?>(null, (a, b) => a == null ? b : min(a, b));
    final upto = first == null || broken == 'gap' ? g.last : first - 1;
    if (upto <= _upto) return false;

    final data = board.updates();
    late int number;
    Future<void> deleteOld(DatabaseExecutor t) async {
      // The previous one is the last that is known to be good, not the last
      // number: that one may be damaged.
      await t.rawDelete(
        'DELETE FROM snapshots WHERE board_id = ? AND number NOT IN (?, ?)',
        [id, number, broken == 'keep' ? number - 1 : _number],
      );
      await t.rawDelete('DELETE FROM updates WHERE board_id = ? AND seq <= ?', [
        id,
        broken == 'order' ? upto : _upto,
      ]);
    }

    if (broken == 'order') {
      number = _number + 1;
      await deleteOld(_db);
    }
    await _db.transaction((t) async {
      number =
          1 +
          ((await t.rawQuery(
                    'SELECT MAX(number) m FROM snapshots WHERE board_id = ?',
                    [id],
                  )).single['m']
                  as int? ??
              0);
      for (final (part, d) in split(data).indexed) {
        await t.insert('snapshots', {
          'board_id': id,
          'number': number,
          'part': part,
          'upto': upto,
          'data': d,
        });
      }
      // Read it back before the old one goes. An error undoes everything.
      final written = join(
        (await t.rawQuery(
          'SELECT data FROM snapshots WHERE board_id = ? AND number = ? '
          'ORDER BY part',
          [id, number],
        )).map((r) => r['data']),
      );
      LoroDoc.decodeImportBlobMeta(written, checkChecksum: true);
      if (written.length != data.length) throw StoreException('Not written');
      if (broken != 'order') await deleteOld(t);
    });
    _number = number;
    _upto = upto;
    _base = data.length;
    _tail =
        (await _db.rawQuery(
              'SELECT COALESCE(SUM(LENGTH(data)), 0) n FROM updates '
              'WHERE board_id = ? AND seq > ?',
              [id, upto],
            )).single['n']!
            as int;
    return true;
  }

  // --- Save a copy

  /// Only what is visible: a new id, a new key, no history. One element at a
  /// time: one that can't be copied is left out and reported in [skipped].
  Future<({OpenBoard board, List<String> skipped})> saveCopy({
    String title = '',
    void Function(Element, Board) copyOne = copyElement, // For the test.
  }) async {
    final copy = Board(freshPeer()), skipped = <String>[];
    for (final e in board.visible()) {
      try {
        copyOne(e, copy);
      } on Object {
        if (broken == 'abort') rethrow;
        copy.elements.delete(e.id); // It may be half written.
        copy.doc.commit();
        skipped.add(e.id);
      }
    }
    return (
      board: await store.create(title: title, from: copy),
      skipped: skipped,
    );
  }

  static void copyElement(Element e, Board to) {
    final text = e.type == 'sticky' || e.type == 'text';
    to.create(
      e.type,
      {...e.fields}
        ..remove('type')
        ..remove('deleted')
        ..removeWhere((k, _) => text && k == 'text'),
      id: e.id,
      text: e.text ?? '',
    );
  }
}

/// One sync between two devices. True if it was complete.
Future<bool> sync(OpenBoard a, OpenBoard b) async {
  final toA = b.board.updates(a.board.version);
  final toB = a.board.updates(b.board.version);
  await a.receive(toA);
  await b.receive(toB);
  return a.board.version == b.board.version;
}

/// Hashes of the images a board uses. Hidden elements count: undo needs them.
Set<String> assetsOf(Board b) => {
  for (final e in b.elements.toJson().values)
    if (e case {'asset': final String h} when assetName.hasMatch(h)) h,
};
final assetName = RegExp(r'^[0-9a-f]{64}$');
