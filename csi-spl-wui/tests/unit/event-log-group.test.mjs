// Spec 162 T5 (10.6, C42; SPL-6819): an error group's columns on the System
// log of Monitoring -> Events. A group is a row of an error.* kind with a
// 16-hex fingerprint; it shows its count, fingerprint, first seen, person and
// issue. Any other row shows none of them, even when it carries the fields.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'

import {
  GROUP_COLUMNS,
  applyLogSheet,
  emptyLogFilters,
  logColumnsOf,
  logGroupOf,
  logRowsOf,
  mockLogPage,
} from '../../src/utils/event-log-scope.mjs'

const FP = '3f9a0c1d2e4b5a6f'
const base = { at: '2026-11-20T09:30:00Z', level: 'error', actor: 'hub', message: 'm', origin_kind: 'component', origin_ref: 'GET /v1/x' }
const group = { fingerprint: FP, first_at: '2026-11-18T07:45:00Z', n: 100, issue_key: 'SPL-77', issue_n: 40, human_id: 'HUM-3' }

describe('event-log-group: C42, what a row shows', () => {
  it('an error group shows n, its fingerprint, first seen, the person and the issue link', () => {
    assert.deepEqual(logGroupOf({ id: 1, kind: 'error.http_server', ...base, ...group }), {
      fingerprint: FP, fp8: '3f9a0c1d', n: 100, first_at: '2026-11-18T07:45:00Z',
      human_id: 'HUM-3', issue_key: 'SPL-77', issue_to: '/issues?issue=SPL-77',
    })
  })
  it('a non-error row carrying group fields shows none of them', () => {
    assert.equal(logGroupOf({ id: 2, kind: 'lease.failover', ...base, level: 'warn', ...group }), null)
    assert.equal(logGroupOf({ id: 3, kind: 'hub.started', ...base, level: 'info', ...group }), null)
  })
  it('an error row with no fingerprint, or a malformed one, is no group', () => {
    assert.equal(logGroupOf({ id: 4, kind: 'error.http_server', ...base }), null)
    assert.equal(logGroupOf({ id: 5, kind: 'error.http_server', ...base, ...group, fingerprint: 'ABC' }), null)
  })
  it('a person is only HUM-<n>, an issue links only a key; no issue, no person is blank', () => {
    const g = logGroupOf({ id: 6, kind: 'error.panic', ...base, ...group, human_id: 'person@example.com', issue_key: '/settings' })
    assert.equal(g && g.human_id, '')
    assert.equal(g && g.issue_key, '')
    assert.equal(g && g.issue_to, '')
    const bare = logGroupOf({ id: 7, kind: 'error.panic', ...base, fingerprint: FP, n: 0 })
    assert.deepEqual(bare && [bare.n, bare.human_id, bare.issue_key], [1, '', ''])
  })
  it('logRowsOf keeps the group fields the hub sends', () => {
    const [r] = logRowsOf({ events: [{ id: 9, kind: 'error.log', ...base, ...group }] })
    assert.equal(logGroupOf(r)?.n, 100)
  })
})

describe('event-log-group: the columns, sort and filter', () => {
  it('System adds count, first seen, person and issue; Workspace does not', () => {
    const sys = logColumnsOf('system').map((c) => c.col)
    const ws = logColumnsOf('workspace').map((c) => c.col)
    for (const c of GROUP_COLUMNS) {
      assert.ok(sys.includes(c.col), c.col)
      assert.ok(!ws.includes(c.col), c.col)
    }
  })
  const rows = [
    { id: 1, kind: 'error.http_server', ...base, ...group, n: 5, fingerprint: '1111111111111111' },
    { id: 2, kind: 'error.http_server', ...base, ...group, n: 50 },
    { id: 3, kind: 'lease.failover', ...base, level: 'warn', ...group, n: 500, fingerprint: '2222222222222222' },
  ]
  it('sorting by count reads only groups; a non-error row counts as none', () => {
    assert.deepEqual(applyLogSheet(rows, { sort: { col: 'n', dir: 'desc' } }).map((r) => r.id), [2, 1, 3])
  })
  it('the count filter finds a fingerprint; the person filter skips a non-error row', () => {
    const f = (col, v) => applyLogSheet(rows, { filters: { ...emptyLogFilters(), [col]: v } }).map((r) => r.id)
    assert.deepEqual(f('n', '3f9a0c1d'), [2])
    assert.deepEqual(f('n', '2222'), [])
    assert.deepEqual(f('person', 'HUM-3'), [2, 1])
    assert.deepEqual(f('first', '2026-11-18'), [2, 1])
  })
  it('the mock System log has one group and a non-error row that shows none', () => {
    const page = mockLogPage('system').events
    assert.deepEqual(page.filter((r) => logGroupOf(r)).map((r) => r.id), [22])
    assert.ok(page.some((r) => r.kind === 'lease.failover' && r.fingerprint && !logGroupOf(r)))
  })
})
