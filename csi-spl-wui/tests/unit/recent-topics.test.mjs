// SPL-7385 (owner HUM-10, t1 4aebdaf5): Recent is "the last 24 hours' most
// visited topics" of "that particular user". The mock (e2e bundle) ranks the
// opens as the hub does (store topic_visits.go): most opens first, then the
// latest open, then the task id; an open older than 24 hours does not count.
//
// Run: node --test tests/unit/recent-topics.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { memoryStore } from '../../src/utils/prefs.mjs'
import {
  MOCK_VISITS_KEY, RECENT_MAX, RECENT_WINDOW_MS,
  mockRecentVisits, mockRecordVisit, rankRecentOpens, recentRowsOf, visitTaskId,
} from '../../src/utils/recent-topics.mjs'
import { LIST_TABS, listTabOf, restoresListTab } from '../../src/utils/list-tabs.mjs'

const A = 'aaaaaaaa-0000-4000-8000-000000000001'
const B = 'bbbbbbbb-0000-4000-8000-000000000002'
const C = 'cccccccc-0000-4000-8000-000000000003'
const NOW = Date.parse('2026-12-06T12:00:00Z')
const H = 60 * 60 * 1000

describe('the left panel list tabs', () => {
  it('are the owner\'s three, in his order (poll 325d9800 answer A)', () => {
    assert.deepEqual([...LIST_TABS], ['channels', 'tags', 'recent'])
    assert.equal(listTabOf('recent'), 'recent')
    assert.equal(listTabOf('dm'), null)
    assert.equal(listTabOf('discussions'), null)
    assert.equal(listTabOf(null), null)
  })
  it('a page that names its place opens its own tab, not the remembered one (a-135 R7 W3)', () => {
    for (const p of ['/', '/lobby', '/t/abc', '/issues']) assert.equal(restoresListTab(p), true, p)
    for (const p of ['/channel', '/channel/general', '/tag', '/tag/ops']) assert.equal(restoresListTab(p), false, p)
  })
})

describe('Recent ranks the last 24 hours of opens', () => {
  it('most opens first, then the latest open; older than 24 h left out', () => {
    const opens = [
      ...Array.from({ length: 5 }, () => ({ task_id: C, at: NOW - RECENT_WINDOW_MS - 1 })),
      { task_id: A, at: NOW - 3 * H }, { task_id: B, at: NOW - 2 * H }, { task_id: B, at: NOW - H },
      { task_id: A, at: NOW - 10 * 60 * 1000 },
    ]
    const rows = rankRecentOpens(opens, NOW)
    assert.deepEqual(rows.map((r) => [r.task_id, r.visits]), [[A, 2], [B, 2]])
    assert.equal(rows[0].last_at, new Date(NOW - 10 * 60 * 1000).toISOString())
  })

  it('keeps at most RECENT_MAX rows', () => {
    const opens = Array.from({ length: RECENT_MAX + 5 }, (_, i) => ({ task_id: `${String(i).padStart(8, '0')}-0000-4000-8000-000000000000`, at: NOW - i }))
    assert.equal(rankRecentOpens(opens, NOW).length, RECENT_MAX)
  })

  it('the mock records opens and drops the stale ones on the next write', () => {
    const store = memoryStore({ [MOCK_VISITS_KEY]: JSON.stringify([{ task_id: C, at: NOW - 25 * H }]) })
    mockRecordVisit(A, NOW - H, store)
    const out = mockRecordVisit(B.toUpperCase(), NOW, store)
    assert.deepEqual(out.topics.map((r) => r.task_id), [B, A])
    assert.equal(JSON.parse(store.getItem(MOCK_VISITS_KEY)).length, 2)
    assert.deepEqual(mockRecentVisits(NOW + 23.5 * H, store).topics.map((r) => r.task_id), [B])
    mockRecordVisit('lobby', NOW, store)
    assert.equal(JSON.parse(store.getItem(MOCK_VISITS_KEY)).length, 2, 'a non-uuid is no open')
  })

  it('cleans a hub answer', () => {
    assert.equal(visitTaskId(' ' + A.toUpperCase()), A)
    assert.equal(visitTaskId('dispatch-4aebdaf5'), '')
    assert.deepEqual(recentRowsOf({ topics: [{ task_id: A, visits: 3, last_at: 'x' }, { task_id: 'no', visits: 1 }, { task_id: B, visits: 0 }] }),
      [{ task_id: A, visits: 3, last_at: 'x' }])
    assert.deepEqual(recentRowsOf(null), [])
  })
})
