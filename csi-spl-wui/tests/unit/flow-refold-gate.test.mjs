// SPL-9750: the Flow's re-read of its newest folded page after a live event
// (src/utils/flow-refold-gate.mjs, wired in src/stores/flow.ts). Counts the
// requests ONE open page sends in 5 simulated minutes, per case, through the
// gate, against origin/master's way (a 400 ms burst timer, `burstBefore`
// below, a copy of the removed code): one read in flight, a growing pause
// after a 503, none while the pane is closed or the tab hidden.
// Run: node tests/unit/flow-refold-gate.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { REFOLD_GAP_MS, REFOLD_SETTLE_MS, flowRefoldGate, refoldPauseMs } from '../../src/utils/flow-refold-gate.mjs'

const MIN5 = 5 * 60_000

/** A hand-wound clock: timers fire only when the test moves time on. */
function clock() {
  let now = 0
  let seq = 0
  const due = new Map()
  return {
    now: () => now,
    setTimeout(fn, ms) {
      const id = ++seq
      due.set(id, { at: now + ms, fn })
      return id
    },
    clearTimeout(id) { due.delete(id) },
    async until(end) {
      for (;;) {
        const next = [...due.entries()].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at || a[0] - b[0])[0]
        if (!next) break
        due.delete(next[0])
        now = next[1].at
        next[1].fn()
        for (let i = 0; i < 8; i++) await Promise.resolve()
      }
      now = end
    },
  }
}

const busy503 = () => Object.assign(new Error('spool 503 view_timeout'), { status: 503, token: 'view_timeout' })

/** The hub: counts reads, the most in flight at once; `latencyMs` and `fail` shape each answer. */
function hub(t, { latencyMs = 50, fail = false } = {}) {
  const h = { reads: 0, inflight: 0, maxInflight: 0 }
  h.read = () => {
    h.reads++
    h.inflight++
    h.maxInflight = Math.max(h.maxInflight, h.inflight)
    return new Promise((resolve, reject) => {
      t.setTimeout(() => {
        h.inflight--
        if (fail) reject(busy503())
        else resolve()
      }, latencyMs)
    })
  }
  return h
}

/** origin/master's refoldSoon: `fn` once, 400 ms after the first of a burst. */
function burstBefore(t, ms, fn) {
  let timer = null
  return () => {
    if (!timer) timer = t.setTimeout(() => { timer = null; fn() }, ms)
  }
}

/**
 * One page for 5 minutes. `events` live events spread evenly over each minute,
 * `reconnects` socket returns over the 5 minutes (each one asks too).
 */
async function run(c, way) {
  const t = clock()
  const h = hub(t, c)
  const open = () => !c.hidden
  const ask = way === 'before'
    ? burstBefore(t, 400, () => { void h.read().catch(() => {}) })
    : flowRefoldGate({ read: h.read, open, timers: t, now: t.now, random: () => 0.5 }).ask
  const perMin = c.events || 0
  for (let m = 0; m < 5; m++) {
    for (let i = 0; i < perMin; i++) t.setTimeout(ask, m * 60_000 + Math.floor((i * 60_000) / perMin) + 1)
  }
  for (let i = 0; i < (c.reconnects || 0); i++) t.setTimeout(ask, Math.floor((i * MIN5) / c.reconnects) + 7)
  await t.until(MIN5)
  return h
}

/* The cases of the brief; each with the live events a busy member's Flow gets. */
const CASES = [
  { name: 'idle', events: 0 },
  { name: 'hub answers 503 view_timeout', events: 10, fail: true },
  { name: 'hub slow (4 s)', events: 50, latencyMs: 4000 },
  { name: 'live drops and returns (10 times)', events: 0, reconnects: 10 },
  { name: '50 live events a minute', events: 50 },
  { name: 'tab hidden', events: 50, hidden: true },
]

describe('requests of one page in 5 minutes (the table)', () => {
  const rows = []
  for (const c of CASES) {
    it(c.name, async () => {
      const before = await run(c, 'before')
      const after = await run(c, 'after')
      rows.push({ case: c.name, before: before.reads, after: after.reads, maxInflightBefore: before.maxInflight, maxInflightAfter: after.maxInflight })
      assert.ok(after.maxInflight <= 1, `one read in flight, saw ${after.maxInflight}`)
      assert.ok(after.reads <= before.reads, `${after.reads} > ${before.reads}`)
    })
  }
  it('5 tabs, one shown, 50 events a minute', async () => {
    const tabs = async (way) => {
      let n = 0
      for (let i = 0; i < 5; i++) n += (await run({ events: 50, hidden: i > 0 }, way)).reads
      return n
    }
    const before = await tabs('before')
    const after = await tabs('after')
    rows.push({ case: '5 tabs, one shown', before, after })
    assert.ok(after <= MIN5 / REFOLD_GAP_MS + 1, `reads ${after}`)
  })
  it('prints the table', () => { console.table(rows) })
})

describe('each repaired case', () => {
  it('50 events a minute: at most one read per gap, not one per event', async () => {
    const h = await run({ events: 50 }, 'after')
    assert.ok(h.reads <= Math.ceil(MIN5 / REFOLD_GAP_MS) + 1, `reads ${h.reads}`)
    assert.ok(h.reads >= 50, `the list still follows the events: reads ${h.reads}`)
  })
  it('a slow hub (4 s): never two reads at once', async () => {
    const h = await run({ events: 50, latencyMs: 4000 }, 'after')
    assert.equal(h.maxInflight, 1)
    assert.ok(h.reads <= MIN5 / REFOLD_GAP_MS + 1, `reads ${h.reads}`)
  })
  it('a 503: the growing pause, not one read per event', async () => {
    const h = await run({ events: 10, fail: true }, 'after')
    /* 10 s, 30 s, 90 s, 300 s, each at least half of it: at most 6 reads in 5 minutes */
    assert.ok(h.reads <= 6, `reads ${h.reads}`)
  })
  it('a hidden tab or a closed pane reads nothing, then once when it shows', async () => {
    const t = clock()
    const h = hub(t)
    let shown = false
    const g = flowRefoldGate({ read: h.read, open: () => shown, timers: t, now: t.now })
    for (let i = 0; i < 50; i++) t.setTimeout(g.ask, i * 1200 + 1)
    await t.until(60_000)
    assert.equal(h.reads, 0)
    shown = true
    g.shown()
    g.shown()
    await t.until(70_000)
    assert.equal(h.reads, 1)
  })
  it('an event during a read is read once more after it, not dropped', async () => {
    const t = clock()
    const h = hub(t, { latencyMs: 1000 })
    const g = flowRefoldGate({ read: h.read, open: () => true, timers: t, now: t.now, gapMs: 0 })
    g.ask()
    await t.until(REFOLD_SETTLE_MS + 10)
    g.ask()
    g.ask()
    await t.until(10_000)
    assert.equal(h.reads, 2)
  })
  it('a good read after a 503 resets the pause', async () => {
    const t = clock()
    let fail = true
    const h = { reads: 0, read: () => { h.reads++; return fail ? Promise.reject(busy503()) : Promise.resolve() } }
    const g = flowRefoldGate({ read: h.read, open: () => true, timers: t, now: t.now, random: () => 0 })
    g.ask()
    await t.until(1000)
    assert.equal(g.busy(), 1)
    fail = false
    await t.until(1000 + 5000)
    assert.equal(h.reads, 2)
    assert.equal(g.busy(), 0)
  })
})

describe('refoldPauseMs', () => {
  it('grows and caps, from half to the whole of each step', () => {
    assert.equal(refoldPauseMs(1, () => 0), 5000)
    assert.equal(refoldPauseMs(1, () => 1), 10000)
    assert.equal(refoldPauseMs(4, () => 0), 150000)
    assert.equal(refoldPauseMs(9, () => 1), 300000)
  })
})

describe('the store asks through the gate', () => {
  const src = readFileSync(new URL('../../src/stores/flow.ts', import.meta.url), 'utf8')
  it('refoldSoon is the gate, not the 400 ms burst', () => {
    assert.match(src, /flowRefoldGate\(\{/)
    assert.doesNotMatch(src, /refoldSoon = burst\(/)
    assert.match(src, /open: \(\) => s\.paneOpen\.value/)
  })
  it('the pane showing reads a page left stale, a reconnect asks the gate', () => {
    assert.match(src, /if \(on\) \{\s*void seen\(f\)\s*f\.refoldShown\(\)/)
    assert.doesNotMatch(src, /mineLoaded\.value\) void readMine\(f, '', true\)/)
  })
})
