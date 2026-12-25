// Control: the undo tests from board_test.dart, on official Yjs.
import * as Y from 'yjs'
import assert from 'node:assert'
const make = id => {
  const d = new Y.Doc(); d.clientID = id
  const e = d.getMap('elements'), o = d.getArray('order')
  const tx = f => d.transact(f, 'local')
  return {
    d, e, o, tx, json: () => ({ ...e.toJSON(), order: o.toJSON() }),
    put: (k, f, text) => tx(() => { const m = new Y.Map(Object.entries(f)); e.set(k, m); if (text) m.set('text', new Y.Text(text)) }),
    text: k => e.get(k).get('text'),
    undoer: () => new Y.UndoManager([e, o], { captureTimeout: 0, trackedOrigins: new Set(['local']) })
  }
}
const sync = (a, b) => { const x = Y.encodeStateAsUpdate(a.d), y = Y.encodeStateAsUpdate(b.d); Y.applyUpdate(b.d, x, 'remote'); Y.applyUpdate(a.d, y, 'remote') }
const kinds = {
  type: b => b.text('n').insert(4, 'X'), erase: b => b.text('n').delete(0, 2), move: b => b.e.get('n').set('x', 9),
  add: b => b.put('new', { type: 'stroke' }), delete: b => b.e.delete('n'), order: b => b.o.insert(0, ['n'])
}
for (const [k, f] of Object.entries(kinds)) {
  const b = make(1); b.put('n', { type: 'sticky', x: 5 }, 'base')
  const u = b.undoer(), before = b.json(); b.tx(() => f(b)); const after = b.json()
  u.undo(); assert.deepEqual(b.json(), before, k); u.redo(); assert.deepEqual(b.json(), after, k)
}
const a = make(1), b = make(2); a.put('n', { type: 'sticky' }, 'base'); sync(a, b)
const ua = a.undoer(); b.undoer()
a.tx(() => a.text('n').insert(4, ' A')); a.put('sa', { type: 'stroke' }); sync(a, b)
b.tx(() => b.text('n').insert(0, 'B ')); b.put('sb', { type: 'stroke' }); sync(a, b)
ua.undo(); sync(a, b); assert(!b.e.has('sa') && b.e.has('sb'))
ua.undo(); sync(a, b); assert.equal(b.text('n').toString(), 'B base'); assert.equal(ua.undo(), null)
ua.redo(); ua.redo(); sync(a, b); assert.equal(b.text('n').toString(), 'B base A'); assert(b.e.has('sa'))
assert.deepEqual(a.json(), b.json())
console.log('official Yjs passes the undo tests')
