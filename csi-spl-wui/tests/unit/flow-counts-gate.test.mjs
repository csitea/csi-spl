// SPL-8183 F2: the Flow badge's count read (counts_only) through one gate
// (src/utils/flow-counts-gate.mjs): a burst of reconnects is one read, fresh
// counts from a live frame make it none, a 503 view_timeout backs off.
// Run: node tests/unit/flow-counts-gate.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { COUNTS_BACKOFF_MS, COUNTS_SETTLE_MS, countsBackoffMs, countsBusy, flowCountsGate } from '../../src/utils/flow-counts-gate.mjs'

/** A hand-wound clock: setTimeout only fires when the test moves time on. */
function clock() {
  let now = 0
  let seq = 0
  const due = new Map()
  return {
    setTimeout(fn, ms) {
      const id = ++seq
      due.set(id, { at: now + ms, fn })
      return id
    },
    clearTimeout(id) { due.delete(id) },
    async tick(ms) {
      const end = now + ms
      for (;;) {
        const next = [...due.entries()].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0]
        if (!next) break
        due.delete(next[0])
        now = next[1].at
        next[1].fn()
        await settle()
      }
      now = end
    },
    pending: () => due.size,
  }
}

/** Let the gate's promises run. */
async function settle() {
  for (let i = 0; i < 5; i++) await Promise.resolve()
}

const busy503 = () => Object.assign(new Error('spool 503 view_timeout'), { status: 503, token: 'view_timeout' })

/** A counts_only reader that counts its calls; `answer` decides each one. */
function reader(answer = () => ({})) {
  const r = { calls: 0, release: [] }
  r.read = () => {
    r.calls++
    const out = answer(r.calls)
    if (out instanceof Error) return Promise.reject(out)
    if (out === 'hold') return new Promise((resolve) => r.release.push(resolve))
    return Promise.resolve(out)
  }
  return r
}

describe('a burst of reconnects', () => {
  it('asks the hub once, not once per reconnect', async () => {
    const t = clock()
    const r = reader()
    const g = flowCountsGate({ read: r.read, timers: t })
    for (let i = 0; i < 8; i++) {
      void g.ask()
      await t.tick(200)
    }
    await t.tick(COUNTS_SETTLE_MS)
    assert.equal(r.calls, 1)
  })
  it('keeps one read in flight: asks while it is on its way wait for it', async () => {
    const t = clock()
    const r = reader(() => 'hold')
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask(0)
    for (let i = 0; i < 5; i++) void g.ask(0)
    await t.tick(10 * COUNTS_SETTLE_MS)
    assert.equal(r.calls, 1)
    r.release[0]({})
    await settle()
    void g.ask(0)
    assert.equal(r.calls, 2, 'after it lands, the next ask reads again')
  })
  it('reads none when a live flow frame brought the counts during the settle', async () => {
    const t = clock()
    const r = reader()
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask()
    await t.tick(COUNTS_SETTLE_MS / 2)
    g.fresh()
    await t.tick(COUNTS_SETTLE_MS)
    assert.equal(r.calls, 0)
  })
  it('a frame before the ask does not skip it (the socket was down since)', async () => {
    const t = clock()
    const r = reader()
    const g = flowCountsGate({ read: r.read, timers: t })
    g.fresh()
    void g.ask()
    await t.tick(COUNTS_SETTLE_MS)
    assert.equal(r.calls, 1)
  })
})

describe('after a 503 view_timeout', () => {
  it('backs off with a growing, capped delay, never a tight retry', async () => {
    const t = clock()
    const r = reader(() => busy503())
    const failed = []
    const g = flowCountsGate({ read: r.read, timers: t, failed: (e) => failed.push(e) })
    void g.ask(0)
    await settle()
    assert.equal(r.calls, 1)
    /* reconnects during the wait read nothing */
    for (let i = 0; i < 5; i++) void g.ask(0)
    await t.tick(COUNTS_BACKOFF_MS[0] - 1)
    assert.equal(r.calls, 1, 'no read inside the first wait')
    await t.tick(1)
    assert.equal(r.calls, 2, 'one retry when the first wait ends')
    await t.tick(COUNTS_BACKOFF_MS[1] - 1)
    assert.equal(r.calls, 2, 'the second wait is longer')
    await t.tick(1)
    assert.equal(r.calls, 3)
    /* the cap: past the last step the wait stays there */
    await t.tick(COUNTS_BACKOFF_MS[2] + COUNTS_BACKOFF_MS[3])
    assert.equal(r.calls, 5)
    await t.tick(COUNTS_BACKOFF_MS[3] - 1)
    assert.equal(r.calls, 5)
    await t.tick(1)
    assert.equal(r.calls, 6)
    assert.equal(g.busy(), 6)
    assert.equal(failed.length, 6, 'each refusal still reaches the store')
  })
  it('a good read ends the back-off', async () => {
    const t = clock()
    const r = reader((n) => (n === 1 ? busy503() : {}))
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask(0)
    await settle()
    await t.tick(COUNTS_BACKOFF_MS[0])
    assert.equal(r.calls, 2)
    assert.equal(g.busy(), 0)
    assert.equal(t.pending(), 0, 'no retry left after a good read')
  })
  it('a frame during the wait makes the retry needless', async () => {
    const t = clock()
    const r = reader(() => busy503())
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask(0)
    await settle()
    g.fresh()
    await t.tick(COUNTS_BACKOFF_MS[0])
    assert.equal(r.calls, 1)
  })
  it('a reconnect after that frame still gets the retry (review N1)', async () => {
    const t = clock()
    const r = reader((n) => (n === 1 ? busy503() : {}))
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask(0)
    await settle()
    g.fresh()
    void g.ask()
    await t.tick(COUNTS_BACKOFF_MS[0])
    assert.equal(r.calls, 2)
    assert.equal(t.pending(), 0)
  })
  it('another refusal (403) does not retry', async () => {
    const t = clock()
    const r = reader(() => Object.assign(new Error('spool 403'), { status: 403 }))
    const g = flowCountsGate({ read: r.read, timers: t })
    void g.ask(0)
    await settle()
    assert.equal(t.pending(), 0)
  })
})

describe('countsBusy / countsBackoffMs', () => {
  it('503 and 429 are busy, the rest is not', () => {
    assert.equal(countsBusy(busy503()), true)
    assert.equal(countsBusy({ status: 429 }), true)
    for (const e of [{ status: 500 }, { status: 403 }, new Error('net'), null]) assert.equal(countsBusy(e), false)
  })
  it('grows, then stays at the cap', () => {
    assert.deepEqual([0, 1, 2, 3, 4, 9].map((n) => countsBackoffMs(n)), [0, ...COUNTS_BACKOFF_MS, COUNTS_BACKOFF_MS[3]])
    for (let i = 1; i < COUNTS_BACKOFF_MS.length; i++) assert.ok(COUNTS_BACKOFF_MS[i] > COUNTS_BACKOFF_MS[i - 1])
  })
})

describe('the store reads the badge through the gate (src/stores/flow.ts)', () => {
  const src = readFileSync(new URL('../../src/stores/flow.ts', import.meta.url), 'utf8')
  it('the counts_only request lives in fetchCounts alone', () => {
    assert.equal(src.match(/countsOnly: true/g)?.length, 1)
    assert.match(src, /async function fetchCounts\(f: Flow\) \{\n[^}]*countsOnly: true/)
  })
  it('startup, reconnect and archive call readCounts, which asks the gate', () => {
    assert.match(src, /function readCounts\(f: Flow, settleMs\?: number\) \{[^}]*flowCountsGate\(\{ read: \(\) => fetchCounts\(f\)[^]*?return f\.countsGate\.ask\(settleMs\)/)
    assert.match(src, /live\.onReconnected\(\(\) => \{\n\s*void readCounts\(f\)\n/)
    assert.match(src, /void readCounts\(f, 0\)\n\}/)
  })
  it('counts landing from a frame or a Mine page tell the gate', () => {
    assert.match(src, /if \(next\) f\.countsGate\?\.fresh\(\)/)
  })
})
