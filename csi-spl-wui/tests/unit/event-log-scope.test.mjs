// Spec 162 B8 (E3, C26; SPL-6766): the scope switch of Monitoring -> Events
// and the Workspace and System logs' rows, columns, sort and filter.
// Workspace shows to the workspace's owner or an admin only, System to an
// admin of the operator workspace only, neither to a plain member; ?log=
// that the reader may not open falls back to Mine.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

import {
  LOG_COLUMNS,
  LOG_KINDS,
  applyLogSheet,
  emptyLogFilters,
  logKindKey,
  logLevelKey,
  logNextBefore,
  logPresentValues,
  logRowsOf,
  logScopeOf,
  logScopeQuery,
  logScopesFor,
  logSortLabel,
  mockLogDelete,
  mockLogPage,
  nextLogSort,
} from '../../src/utils/event-log-scope.mjs'
import { monitoringStaff } from '../../src/utils/monitoring-tabs.mjs'

const who = (me, operator = false) => logScopesFor({ staff: monitoringStaff(me), operator })

describe('event-log-scope: C26, who sees which log', () => {
  it('a plain member sees no switch (Mine only)', () => {
    assert.deepEqual(who({ role: 'member', roles: ['member'] }), ['mine'])
  })
  it('the workspace owner and an admin see Workspace, not System', () => {
    assert.deepEqual(who({ tenantOwner: true, role: 'member' }), ['mine', 'workspace'])
    assert.deepEqual(who({ role: 'member', roles: ['member', 'admin'] }), ['mine', 'workspace'])
  })
  it('an operator workspace admin sees System; with admin here Workspace too', () => {
    assert.deepEqual(who({ role: 'member' }, true), ['mine', 'system'])
    assert.deepEqual(who({ role: 'admin' }, true), ['mine', 'workspace', 'system'])
  })
  it('me not read yet is Mine only', () => {
    assert.deepEqual(who(null), ['mine'])
  })
  it('?log=system for a plain member falls back to Mine', () => {
    assert.equal(logScopeOf({ log: 'system' }, who({ role: 'member' })), 'mine')
    assert.equal(logScopeOf({ log: 'workspace' }, who({ role: 'member' })), 'mine')
  })
  it('?log= opens the log the reader may open; junk and none are Mine', () => {
    const all = who({ role: 'admin' }, true)
    assert.equal(logScopeOf({ log: 'system' }, all), 'system')
    assert.equal(logScopeOf({ log: ['workspace'] }, all), 'workspace')
    assert.equal(logScopeOf({ log: 'bogus' }, all), 'mine')
    assert.equal(logScopeOf({}, all), 'mine')
    assert.equal(logScopeOf(null, all), 'mine')
  })
  it('the query: Mine drops ?log=, the others set it, other keys stay', () => {
    assert.deepEqual(logScopeQuery('system', { a: '1' }), { a: '1', log: 'system' })
    assert.deepEqual(logScopeQuery('mine', { a: '1', log: 'system' }), { a: '1' })
  })
})

const row = (o) => ({ id: 1, at: '2026-11-20T09:00:00Z', kind: 'hub.started', level: 'info', actor: 'hub', message: 'm', origin_kind: '', origin_ref: '', ...o })

describe('event-log-scope: rows and labels', () => {
  it('logRowsOf keeps the fields, coerces, skips junk; group fields stay for T5', () => {
    const rows = logRowsOf({ events: [null, { id: 'x' }, { id: 3, kind: 'lease.failover', level: 'warn', n: 4 }] })
    assert.equal(rows.length, 1)
    assert.equal(rows[0].kind, 'lease.failover')
    assert.equal(rows[0].actor, '')
    assert.equal(rows[0].n, 4)
    assert.deepEqual(logRowsOf(null), [])
  })
  it('next_before: a positive id, else 0', () => {
    assert.equal(logNextBefore({ next_before: 12 }), 12)
    assert.equal(logNextBefore({ next_before: 0 }), 0)
    assert.equal(logNextBefore(null), 0)
  })
  it('the kinds are the hub list (store/log_events.go), each with its key in en.json', () => {
    const go = readFileSync(new URL('../../../csi-spl-api/src/go/spool-hub-api/internal/store/log_events.go', import.meta.url), 'utf8')
    const hub = [...go.matchAll(/^\s*LogKind\w+\s*=\s*"([a-z._]+)"/gm)].map((m) => m[1])
    assert.deepEqual([...LOG_KINDS], hub)
    const en = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8'))
    const at = (k) => k.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), en)
    for (const k of LOG_KINDS) assert.equal(typeof at(logKindKey(k)), 'string', k)
    for (const c of LOG_COLUMNS) assert.equal(typeof at(c.key), 'string', c.key)
  })
  it('an unknown kind or level has no key (shown as written)', () => {
    assert.equal(logKindKey('new.kind'), '')
    assert.equal(logLevelKey('warn'), 'events.level.warn')
    assert.equal(logLevelKey('debug'), '')
  })
})

describe('event-log-scope: sort and filter', () => {
  const rows = [
    row({ id: 1, at: '2026-11-20T09:00:00Z', kind: 'hub.started', actor: 'hub' }),
    row({ id: 2, at: '2026-11-20T10:00:00Z', kind: 'lease.failover', level: 'warn', actor: 'c-002@box-b', origin_kind: 'component', origin_ref: 'lease/main/orchestrator' }),
    row({ id: 3, at: '2026-11-21T08:00:00Z', kind: 'member.invited', actor: 'HUM-1', origin_kind: 'issue', origin_ref: 'SPL-12' }),
  ]
  it('no sort: newest first', () => {
    assert.deepEqual(applyLogSheet(rows).map((r) => r.id), [3, 2, 1])
  })
  it('a column sort cycles asc, desc, none', () => {
    let s = nextLogSort('actor', { col: '', dir: '' })
    assert.deepEqual(applyLogSheet(rows, { sort: s }).map((r) => r.actor), ['c-002@box-b', 'hub', 'HUM-1'])
    s = nextLogSort('actor', s)
    assert.equal(s.dir, 'desc')
    assert.deepEqual(nextLogSort('actor', s), { col: '', dir: '' })
    assert.equal(logSortLabel({ col: '', dir: '' }).colKey, 'events.col_when')
  })
  it('filters: a kind choice, a level choice, origin text, a UTC day; pinId stays', () => {
    const f = (o) => ({ ...emptyLogFilters(), ...o })
    assert.deepEqual(applyLogSheet(rows, { filters: f({ kind: 'lease.failover' }) }).map((r) => r.id), [2])
    assert.deepEqual(applyLogSheet(rows, { filters: f({ level: 'info' }) }).map((r) => r.id), [3, 1])
    assert.deepEqual(applyLogSheet(rows, { filters: f({ origin: 'spl-12' }) }).map((r) => r.id), [3])
    assert.deepEqual(applyLogSheet(rows, { filters: f({ when: '2026-11-21' }) }).map((r) => r.id), [3])
    assert.deepEqual(applyLogSheet(rows, { filters: f({ kind: 'lease.failover' }), pinId: '1' }).map((r) => r.id), [2, 1])
  })
  it('the present choices of a column', () => {
    assert.deepEqual(logPresentValues(rows, 'level'), ['info', 'warn'])
  })
  it('never mutates the rows', () => {
    const copy = rows.map((r) => r.id)
    applyLogSheet(rows, { sort: { col: 'when', dir: 'asc' } })
    assert.deepEqual(rows.map((r) => r.id), copy)
  })
})

describe('event-log-scope: the mock logs', () => {
  it('a page pages by next_before', () => {
    const p = mockLogPage('system', { limit: 2 })
    assert.equal(p.events.length, 2)
    assert.equal(mockLogPage('system', { limit: 2, before: p.next_before }).events.length, 1)
  })
  it('a delete removes the named rows and leaves one log.deleted row', () => {
    const before = mockLogPage('workspace').events.map((r) => r.id)
    assert.deepEqual(mockLogDelete('workspace', before.slice(0, 2)), { deleted: 2 })
    const after = mockLogPage('workspace').events
    assert.equal(after[0].kind, 'log.deleted')
    assert.equal(after[0].message, '2 rows deleted')
    assert.equal(after.length, before.length - 1)
  })
})
