// SPL-9716: a failed read of a discussion's issues is tried again, a bounded
// number of times with a growing pause, and once per wake after that.
// CONTROL: before SPL-9716 src/utils/issue-chips-read.mjs did not exist (one
// failed read left the row away), so every case fails at the import.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { CHIPS_RETRY_MS, chipsReader } from '../../src/utils/issue-chips-read.mjs'

const settle = () => new Promise((r) => setImmediate(r))

/* a reader on hand-driven reads and timers */
function rig() {
  const calls = []
  const shown = []
  const timers = []
  const r = chipsReader({
    read: (id) => new Promise((resolve, reject) => calls.push({ id, resolve, reject })),
    show: (d) => shown.push(d),
    setTimer: (fn, ms) => { const t = { fn, ms, live: true }; timers.push(t); return t },
    clearTimer: (t) => { if (t) t.live = false },
  })
  const live = () => timers.filter((t) => t.live)
  return { r, calls, shown, timers, live,
    fail: async (k) => { calls[k].reject(new Error('down')); await settle() },
    answer: async (k, d) => { calls[k].resolve(d); await settle() },
    fire: async () => { const [t] = live(); t.live = false; t.fn(); await settle() } }
}

describe('the issues row reads again after a failure (SPL-9716)', () => {
  it('a failed first read, then a good one: the row comes without a re-open', async () => {
    const x = rig()
    void x.r.open('a')
    await x.fail(0)
    assert.deepEqual(x.shown, [null])
    await x.fire()
    await x.answer(1, 'A')
    assert.deepEqual(x.shown, [null, 'A'])
    assert.equal(x.live().length, 0, 'no read after a good one')
    await x.r.wake()
    assert.equal(x.calls.length, 2, 'a wake after a good read reads nothing')
  })
  it('the tries are bounded, the pauses grow; then each wake reads once', async () => {
    const x = rig()
    void x.r.open('a')
    for (let k = 0; k < CHIPS_RETRY_MS.length; k++) { await x.fail(k); await x.fire() }
    await x.fail(CHIPS_RETRY_MS.length)
    assert.deepEqual(x.timers.map((t) => t.ms), CHIPS_RETRY_MS)
    assert.ok(CHIPS_RETRY_MS.every((ms, k) => k === 0 || ms > CHIPS_RETRY_MS[k - 1]))
    assert.equal(x.live().length, 0, 'it stops')
    const n = x.calls.length
    void x.r.wake()
    void x.r.wake()
    assert.equal(x.calls.length, n + 1, 'online and visible together: one read')
    await x.fail(n)
    assert.equal(x.live().length, 0, 'a failed wake starts no new series')
    void x.r.wake()
    await x.answer(n + 1, 'A')
    assert.deepEqual(x.shown, [null, 'A'])
  })
  it('a wake during a pause takes the place of the pending try', async () => {
    const x = rig()
    void x.r.open('a')
    await x.fail(0)
    void x.r.wake()
    assert.equal(x.calls.length, 2)
    assert.equal(x.live().length, 0)
  })
  it('a late answer or failure of another discussion never lands', async () => {
    const x = rig()
    void x.r.open('a')
    void x.r.open('b')
    await x.answer(1, 'B')
    await x.answer(0, 'A')
    assert.deepEqual(x.shown, [null, null, 'B'])
    void x.r.open('c')
    void x.r.open('d')
    await x.fail(2)
    assert.equal(x.live().length, 0, 'c is gone: its failure plans no read')
    await x.fail(3)
    void x.r.open('')
    assert.equal(x.live().length, 0, 'closed: the pending try is off')
  })
  it('a failed read of the same discussion does not empty the row', async () => {
    const x = rig()
    void x.r.open('a')
    await x.answer(0, 'A')
    void x.r.open('a')
    await x.fail(1)
    assert.deepEqual(x.shown, [null, 'A'])
  })
  it('stop: no read and no answer after it', async () => {
    const x = rig()
    void x.r.open('a')
    await x.fail(0)
    x.r.stop()
    assert.equal(x.live().length, 0)
    await x.r.wake()
    assert.equal(x.calls.length, 1)
  })
})
