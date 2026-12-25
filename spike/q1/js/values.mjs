// One value per update: does each side read what the other wrote?
import * as Y from 'yjs'
import fs from 'node:fs'
const dir = process.argv[2]
for (const [k, v] of Object.entries(JSON.parse(fs.readFileSync(`${dir}/values-dart.json`)))) {
  const d = new Y.Doc()
  let got
  try { Y.applyUpdate(d, Buffer.from(v.update, 'base64')); got = JSON.stringify(d.getMap('elements').get('v')) } catch (e) { got = 'THROWS ' + e.message.slice(0, 60) }
  console.log(`dart to Yjs  ${k.padEnd(8)} ${got === v.json ? 'ok' : `WRONG ${got}, sent ${v.json}`}`)
}
const vals = { int: 7, neg: -2, half: 1.5, tenth: 0.1, big: 4294967296, text: 'é🙂', bool: true, nil: null, ints: [1, 2], mixed: [1, 1.5, -2], object: { a: 1.5 } }
fs.writeFileSync(`${dir}/values-js.json`, JSON.stringify(Object.fromEntries(Object.entries(vals).map(([k, v]) => {
  const d = new Y.Doc(); d.getMap('elements').set('v', v)
  return [k, { json: JSON.stringify(v), update: Buffer.from(Y.encodeStateAsUpdate(d)).toString('base64') }]
}))))
