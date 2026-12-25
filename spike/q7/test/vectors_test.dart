// Test 1: the CPACE-X25519-SHA512 values from Appendix B.1 that our mode uses.
import 'dart:convert';

import 'package:q7_spike/cpace.dart';
import 'package:test/test.dart';

List<int> h(String s) => [
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
];
String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

final prs = ascii.encode('Password');
final ci = h('0b415f696e69746961746f720b425f726573706f6e646572');
final sid = h('7e4b4791d6a8ef019b936c79fb7f2c57');
const g = 'd04bf6d41f6a289632a2e929fa29bebd51092512a7829fdde7d314b62f05a73f';
final ya = h(
  '21b4f4bd9e64ed355c3eb676a28ebedaf6d8f17bdc365995b319097153044080',
);
final yb = h(
  '848b0779ff415f0af4ea14df9dd1d3c29ac41d836c7808896c4eba19c51ac40a',
);
const shareA =
    '1d13c89278cdadd826f6d8d7f887701430f8380ddc17611cdd6dc989ce0c9f32';
const shareB =
    '248cccf6d5cdc3646f0ad593f9e6cef4e69d4945f8372e623512ecea32185623';
const isk =
    '6e19b875f7a561d6b3ca3dbb9ef42ac55de3e717881018204b8922b4d5e53bb2'
    'aa82c300bea7b65d2b671da71922ddf6472301b79bc270adfa8bf413285f2263';

// u, expected result, must abort. From B.1.10.
const zero = '0000000000000000000000000000000000000000000000000000000000000000';
const lowOrder = [
  [zero, zero],
  ['0100000000000000000000000000000000000000000000000000000000000000', zero],
  ['ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f', zero],
  ['e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800', zero],
  ['5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157', zero],
  ['edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f', zero],
  [
    'daffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    'd8e2c776bbacd510d09fd9278b7edcd25fc5ae9adfba3b6e040e8d3b71b21806',
  ],
  ['eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f', zero],
  [
    'dbffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    'c85c655ebe8be44ba9c0ffde69f2fe10194458d137f09bbff725ce58803cdb38',
  ],
  [
    'd9ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    'db64dafa9b8fdd136914e61461935fe92aa372cb056314e1231bc4ec12417456',
  ],
  [
    'cdeb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b880',
    'e062dcd5376d58297be2618c7498f55baa07d7e03184e8aada20bca28888bf7a',
  ],
  [
    '4c9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f11d7',
    '993c6ad11c4c29da9a56f7691fd0ff8d732e49de6250b6c2e80003ff4629a175',
  ],
];

void main() {
  test('1a generator', () async {
    expect(generatorString(prs, ci, sid).length, 170);
    expect(hex(await generator(prs, ci, sid)), g);
  });

  test('1b shares, shared secret and ISK', () async {
    expect(hex(await scalarMult(ya, h(g))), shareA);
    expect(hex(await scalarMult(yb, h(g))), shareB);
    final transcript = lv([
      h(shareA),
      ascii.encode('ADa'),
      h(shareB),
      ascii.encode('ADb'),
    ]);
    Future<String> run(List<int> y, String peer) async => hex(
      await deriveIsk(
        scalar: y,
        peerShare: h(peer),
        sid: sid,
        transcript: transcript,
      ),
    );
    expect(await run(ya, shareB), isk);
    expect(await run(yb, shareA), isk);
  });

  test('1c invalid shares give the listed results and are refused', () async {
    final s = h(
      'af46e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449aff',
    );
    for (final [u, q] in lowOrder) {
      expect(hex(await scalarMult(s, h(u))), q, reason: u);
      if (q == zero) {
        await expectLater(
          deriveIsk(scalar: s, peerShare: h(u), sid: sid, transcript: const []),
          throwsA(isA<CPaceAbort>()),
          reason: u,
        );
      }
    }
  });
}
