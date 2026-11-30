// Spec 071 7.4.1 + 7.8 "summary table" (SPL-6239 row T9): the row builder of
// the summary table at the top of Monitoring > Boxes. One row per box in the
// order given, every reading from the box's NEWEST sample (as the card below
// it), RAM used % and the fullest mount's df Use% rounded up; a box with no
// sample has no readings (the table says boxes.now_none), never 0.
//
// Spec 071 8.5 + 8.8.1 "WUI summary + refresh" (row T15): the readings are
// the sample's own htop / df values (CPU %, load 1/5/15, RAM and swap used
// of total, the fullest mount's used of size), a value an older box did not
// send is null (never 0), and a refresh answer folds in without blanking a
// box: a fresh row is added, a stale box keeps its last row and reads stale,
// a never box reads never.
//
// Red control: drop the stale branch of mergeBoxRefresh (keep only fresh
// states): "a stale box keeps its last row and reads stale" fails.
//
// Run: node tests/unit/box-summary.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { boxSnapshotsOf, memUsedPct, mergeBoxRefresh } from '../../src/utils/box-resources.mjs'
import { boxSummaryRows, snapshotTime, summarySampleOf } from '../../src/utils/box-summary.mjs'
import { setTimeZoneSource } from '../../src/utils/date-iso.mjs'

const OLD = { box: 'box-a', at: '2026-11-22T09:00:00Z', load1: 0.5, load5: 0.4, load15: 0.3, cpus: 4, mem_total_kb: 1000, mem_avail_kb: 900, swap_used_kb: 0, agents_live: 1 }
const NEW = {
  box: 'box-a', at: '2026-11-22T09:05:00Z', load1: 2.25, load5: 1.5, load15: 1.25, cpus: 4, mem_total_kb: 1000, mem_avail_kb: 333, swap_used_kb: 64, agents_live: 3,
  disks: [{ mount: '/', total_kb: 1000, avail_kb: 600, used_kb: 300 }, { mount: '/var', total_kb: 1000, avail_kb: 50, used_kb: 900 }],
  cpu_pct: 41.7, swap_total_kb: 2048,
}

describe('memUsedPct', () => {
  it('used / (used + avail), rounded up; 0 with nothing reported', () => {
    assert.equal(memUsedPct({ memUsedKB: 667, memAvailKB: 333 }), 67)
    assert.equal(memUsedPct({ memUsedKB: 1, memAvailKB: 999 }), 1)
    assert.equal(memUsedPct({ memUsedKB: 0, memAvailKB: 0 }), 0)
    assert.equal(memUsedPct(null), 0)
  })
})

describe('boxSummaryRows', () => {
  const boxes = [
    { id: 'box-a', tag: 'a', online: true },
    { id: 'box-b', tag: 'b', online: false },
  ]
  /* the older sample first: the newest must win wherever it sits */
  const rows = boxSummaryRows(boxes, [OLD, NEW, { ...OLD, box: 'box-z' }])

  it('one row per box, in the order given, no state before a refresh', () => {
    assert.deepEqual(rows.map((r) => [r.id, r.tag, r.online, r.state]), [['box-a', 'a', true, ''], ['box-b', 'b', false, '']])
  })
  it('the readings are the newest sample\'s htop and df values', () => {
    assert.deepEqual(rows[0].sample, {
      at: '2026-11-22T09:05:00Z', cpuPct: 41.7, load1: 2.25, load5: 1.5, load15: 1.25, cpus: 4,
      ramUsedKB: 667, ramTotalKB: 1000, ramPct: 67, swapUsedKB: 64, swapTotalKB: 2048,
      disk: { mount: '/var', usedKB: 900, totalKB: 1000, pct: 95 }, agentsLive: 3,
    })
  })
  it('a box with no sample has none, never zeros', () => {
    assert.equal(rows[1].sample, null)
  })
  it('an older box: no CPU % and no swap total (null, never 0), no fullest disk', () => {
    const s = summarySampleOf(OLD)
    assert.equal(s.cpuPct, null)
    assert.equal(s.swapTotalKB, null)
    assert.equal(s.disk, null)
    assert.equal(s.ramPct, 10)
  })
  it('a disk without df Used falls back to size - avail', () => {
    const s = summarySampleOf({ ...OLD, disks: [{ mount: '/', total_kb: 1000, avail_kb: 250 }] })
    assert.deepEqual(s.disk, { mount: '/', usedKB: 750, totalKB: 1000, pct: 75 })
  })
  it('the states of the last refresh ride their rows', () => {
    const st = boxSummaryRows(boxes, [NEW], { 'box-a': 'stale', 'box-b': 'never' })
    assert.deepEqual(st.map((r) => r.state), ['stale', 'never'])
  })
  it('no boxes, no rows', () => {
    assert.deepEqual(boxSummaryRows(null, [NEW]), [])
  })
})

describe('mergeBoxRefresh', () => {
  const FRESH = { ...NEW, at: '2026-11-22T09:06:00Z', cpu_pct: 12.5 }
  const answer = {
    asked_at: '2026-11-22T09:05:59Z',
    wait_ms: 900,
    boxes: [
      { box: 'box-a', state: 'fresh', row: FRESH, snapshot: { at: FRESH.at, cpu_cores_pct: [10, 15] } },
      { box: 'box-c', state: 'stale', row: OLD },
      { box: 'box-d', state: 'never', row: null },
      { box: 'box-e', state: 'bogus', row: null },
    ],
  }
  const m = mergeBoxRefresh([OLD, NEW, { ...OLD, box: 'box-c' }], { 'box-c': { at: OLD.at } }, answer)

  it('a fresh box gets its new row, and the table reads it', () => {
    assert.equal(m.states['box-a'], 'fresh')
    const [row] = boxSummaryRows([{ id: 'box-a', tag: 'a', online: true }], m.rows, m.states)
    assert.equal(row.sample.at, '2026-11-22T09:06:00Z')
    assert.equal(row.sample.cpuPct, 12.5)
    assert.equal(row.state, 'fresh')
  })
  it('a stale box keeps its last row and reads stale', () => {
    assert.equal(m.states['box-c'], 'stale')
    const [row] = boxSummaryRows([{ id: 'box-c', tag: 'c', online: true }], m.rows, m.states)
    assert.equal(row.sample.at, OLD.at)
    assert.equal(row.state, 'stale')
  })
  it('a never box reads never, with no sample', () => {
    const [row] = boxSummaryRows([{ id: 'box-d', tag: 'd', online: false }], m.rows, m.states)
    assert.equal(row.state, 'never')
    assert.equal(row.sample, null)
  })
  it('a row already held is not added twice; nothing is dropped', () => {
    assert.equal(m.rows.length, 4)
    assert.equal(m.rows.filter((r) => r.box === 'box-c').length, 1)
  })
  it('an unknown state is not kept', () => {
    assert.equal('box-e' in m.states, false)
  })
  it('the answer\'s snapshot replaces the box\'s, the others stay', () => {
    assert.deepEqual(m.snapshots['box-a'], { at: FRESH.at, cpu_cores_pct: [10, 15] })
    assert.deepEqual(m.snapshots['box-c'], { at: OLD.at })
  })
  it('a body that is not an answer changes nothing', () => {
    const n = mergeBoxRefresh([OLD], {}, null)
    assert.deepEqual(n, { rows: [OLD], snapshots: {}, states: {} })
  })
})

describe('boxSnapshotsOf', () => {
  it('the read\'s snapshots per box; {} from a hub that serves none', () => {
    assert.deepEqual(boxSnapshotsOf({ snapshots: { 'box-a': { at: 'x' }, '': { at: 'y' }, 'box-b': [] } }), { 'box-a': { at: 'x' } })
    assert.deepEqual(boxSnapshotsOf({ rows: [] }), {})
    assert.deepEqual(boxSnapshotsOf(null), {})
  })
})

describe('snapshotTime', () => {
  it('the clock with seconds for today, the date for an older day, "" for none', () => {
    setTimeZoneSource(() => 'UTC')
    const now = Date.parse('2026-11-22T12:00:00Z')
    assert.equal(snapshotTime('2026-11-22T11:59:30Z', now), '11:59:30')
    assert.equal(snapshotTime('2026-11-01T11:59:30Z', now), '2026-11-01 11:59')
    assert.equal(snapshotTime('', now), '')
    setTimeZoneSource(() => '')
  })
})
