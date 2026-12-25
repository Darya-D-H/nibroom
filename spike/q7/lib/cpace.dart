// CPACE-X25519-SHA512 from draft-irtf-cfrg-cpace-21, initiator/responder mode.
// Spike code: not reviewed, not for release.
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

// --- Field arithmetic mod 2^255 - 19: 16 limbs of 16 bits, no branches on
// secret values. Same construction as TweetNaCl. Needs 64-bit ints, so no web.

typedef Fe = Int64List;

final _p = BigInt.two.pow(255) - BigInt.from(19);

Fe _small(int n) => Fe(16)
  ..[0] = n & 0xffff
  ..[1] = n >> 16;

Fe _add(Fe a, Fe b) {
  final o = Fe(16);
  for (var i = 0; i < 16; i++) {
    o[i] = a[i] + b[i];
  }
  return o;
}

Fe _sub(Fe a, Fe b) {
  final o = Fe(16);
  for (var i = 0; i < 16; i++) {
    o[i] = a[i] - b[i];
  }
  return o;
}

void _carry(Fe o) {
  for (var i = 0; i < 16; i++) {
    final c = o[i] >> 16;
    o[i] -= c << 16;
    if (i < 15) {
      o[i + 1] += c;
    } else {
      o[0] += 38 * c;
    }
  }
}

Fe _mul(Fe a, Fe b) {
  final t = Int64List(31);
  for (var i = 0; i < 16; i++) {
    for (var j = 0; j < 16; j++) {
      t[i + j] += a[i] * b[j];
    }
  }
  final o = Fe(16);
  for (var i = 0; i < 16; i++) {
    o[i] = t[i] + (i < 15 ? 38 * t[i + 16] : 0);
  }
  _carry(o);
  _carry(o);
  return o;
}

/// [exponent] is always a public constant, so branching on its bits is safe.
Fe _pow(Fe a, BigInt exponent) {
  var r = _small(1);
  for (var i = exponent.bitLength - 1; i >= 0; i--) {
    r = _mul(r, r);
    if ((exponent >> i).isOdd) r = _mul(r, a);
  }
  return r;
}

Fe _decode(List<int> b) {
  final o = Fe(16);
  for (var i = 0; i < 16; i++) {
    o[i] = b[2 * i] | (b[2 * i + 1] << 8);
  }
  o[15] &= 0x7fff;
  return o;
}

Uint8List _encode(Fe a) {
  final t = Fe.fromList(a);
  _carry(t);
  _carry(t);
  _carry(t);
  for (var round = 0; round < 2; round++) {
    final m = Fe(16);
    m[0] = t[0] - 0xffed;
    for (var i = 1; i < 16; i++) {
      m[i] = t[i] - (i == 15 ? 0x7fff : 0xffff) - ((m[i - 1] >> 16) & 1);
      m[i - 1] &= 0xffff;
    }
    final keep = -((m[15] >> 16) & 1); // all ones when t < p
    m[15] &= 0xffff;
    for (var i = 0; i < 16; i++) {
      t[i] = (t[i] & keep) | (m[i] & ~keep);
    }
  }
  final out = Uint8List(32);
  for (var i = 0; i < 16; i++) {
    out[2 * i] = t[i] & 0xff;
    out[2 * i + 1] = t[i] >> 8;
  }
  return out;
}

Uint8List elligator2(List<int> hash) {
  final one = _small(1), a = _small(486662);
  final r = _decode(hash);
  final r2 = _mul(r, r);
  final denominator = _add(one, _add(r2, r2));
  final v = _sub(Fe(16), _mul(a, _pow(denominator, _p - BigInt.two)));
  // v^3 + A v^2 + v
  final curve = _mul(v, _add(_mul(v, _add(v, a)), one));
  final e = _pow(curve, (_p - BigInt.one) >> 1); // 1 or -1
  final x = _sub(_mul(e, v), _mul(_sub(one, e), _small(243331)));
  return _encode(x);
}

// --- CPace

class CPaceAbort implements Exception {
  final String reason;
  CPaceAbort(this.reason);
  @override
  String toString() => 'CPaceAbort: $reason';
}

Uint8List lv(List<List<int>> parts) {
  final out = BytesBuilder();
  for (final part in parts) {
    var n = part.length;
    while (n >= 128) {
      out.addByte((n & 0x7f) | 0x80);
      n >>= 7;
    }
    out.addByte(n);
    out.add(part);
  }
  return out.toBytes();
}

final _dsi = ascii.encode('CPace255');

Uint8List generatorString(List<int> prs, List<int> ci, List<int> sid) {
  final pad = 128 - 1 - lv([prs]).length - lv([_dsi]).length;
  return lv([_dsi, prs, Uint8List(pad < 0 ? 0 : pad), ci, sid]);
}

Future<Uint8List> generator(List<int> prs, List<int> ci, List<int> sid) async {
  final hash = await Sha512().hash(generatorString(prs, ci, sid));
  return elligator2(hash.bytes.sublist(0, 32));
}

/// X25519 with any u-coordinate as the base point.
Future<Uint8List> scalarMult(List<int> scalar, List<int> u) async {
  SimplePublicKey point(List<int> b) =>
      SimplePublicKey(b, type: KeyPairType.x25519);
  final shared = await X25519().sharedSecretKey(
    // The public half is unused here, but the constructor asks for one.
    keyPair: SimpleKeyPairData(
      scalar,
      publicKey: point(Uint8List(32)),
      type: KeyPairType.x25519,
    ),
    remotePublicKey: point(u),
  );
  return Uint8List.fromList(await shared.extractBytes());
}

Future<Uint8List> deriveIsk({
  required List<int> scalar,
  required List<int> peerShare,
  required List<int> sid,
  required List<int> transcript,
}) async {
  if (peerShare.length != 32) throw CPaceAbort('bad share length');
  final k = await scalarMult(scalar, peerShare);
  if (k.fold(0, (a, b) => a | b) == 0) throw CPaceAbort('low-order share');
  final hash = await Sha512().hash([
    ...lv([ascii.encode('CPace255_ISK'), sid, k]),
    ...transcript,
  ]);
  return Uint8List.fromList(hash.bytes);
}

Future<List<int>> confirmTag(
  List<int> isk,
  List<int> sid,
  List<int> share,
  List<int> ad,
) async {
  final macKey = await Sha512().hash([
    ...ascii.encode('CPaceMac'),
    ...sid,
    ...isk,
  ]);
  final mac = await Hmac.sha512().calculateMac(
    lv([share, ad]),
    secretKey: SecretKey(macKey.bytes),
  );
  return mac.bytes;
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
