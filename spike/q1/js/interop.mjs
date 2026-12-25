// Replays sessions recorded by Dart in official Yjs, then records its own for Dart to replay.
import * as Y from 'yjs'
import fs from 'node:fs'

const json = d => {
  const e = d.getMap('elements').toJSON()
  const sorted = o => o && typeof o === 'object' && !Array.isArray(o)
    ? Object.fromEntries(Object.keys(o).sort().map(k => [k, o[k]])) : o
  return JSON.stringify({ elements: Object.fromEntries(Object.keys(e).sort().map(k => [k, sorted(e[k])])), order: d.getArray('order').toJSON() },
    // yrs stores whole numbers as BigInt.
    (_, v) => typeof v === 'bigint' ? Number(v) : v)
}
const board = id => { const d = new Y.Doc(); d.clientID = id; d.getMap('elements'); d.getArray('order'); return d }
const dir = process.argv[2]
let bad = 0
const sessions = JSON.parse(fs.readFileSync(`${dir}/dart.json`))
for (const s of sessions) {
  const d = board(99)
  for (const u of s.updates) Y.applyUpdate(d, Buffer.from(u, 'base64'))
  if (json(d) !== s.json) { if (!bad++) console.log(`seed ${s.seed}\n yjs  ${json(d)}\n dart ${s.json}`) }
}
console.log(`Yjs replayed ${sessions.length} Dart sessions, ${bad} differ`)

let x = 12345
const r = n => (x = (x * 1103515245 + 12345) % 2147483648) % n
const out = []
for (let seed = 0; seed < 200; seed++) {
  const ds = [1, 2, 3].map(board), ups = []
  ds.forEach(d => d.on('update', (u, o) => { if (o !== 'remote') ups.push(u) }))
  for (let i = 0; i < 60; i++) {
    const d = ds[r(3)], e = d.getMap('elements'), o = d.getArray('order'), ids = [...e.keys()].sort()
    const id = ids[r(ids.length || 1)], k = r(8)
    if (k < 2 || !id) d.transact(() => {
      const m = new Y.Map(), n = `${d.clientID}-${i}`; e.set(n, m); m.set('type', 'sticky')
      const t = new Y.Text(); m.set('text', t); t.insert(0, 'hi 🙂'); m.set('points', [1.5, i, -2]); o.insert(r(o.length + 1), [n])
    })
    else if (k < 5) { const t = e.get(id).get('text'); t.insert(r(3) ? t.length : 0, 'xyz'[r(3)] + 'é🎈') }
    else if (k < 6) { const t = e.get(id).get('text'); if (t.length > 2) t.delete(0, 2) }
    else if (k < 7) e.delete(id)
    else Y.applyUpdate(ds[r(3)], Y.encodeStateAsUpdate(d), 'remote')
  }
  for (const a of ds) for (const b of ds) Y.applyUpdate(b, Y.encodeStateAsUpdate(a), 'remote')
  for (let i = ups.length - 1; i > 0; i--) { const j = r(i + 1);[ups[i], ups[j]] = [ups[j], ups[i]] }
  out.push({ seed, json: json(ds[0]), updates: ups.map(u => Buffer.from(u).toString('base64')) })
}
fs.writeFileSync(`${dir}/js.json`, JSON.stringify(out))
process.exitCode = bad ? 1 : 0
