// SPL-8992 (owner HUM-10, t1 b53a052b, msg fa4319c9): "the archived issues
// MUST be shown always at the end of the list ... REGARDLESS Of by which
// attribute is sorted". Every order the Issues list uses (sortIssues, the
// hub's paged orderIssues, the sheet's sortSheet, groupIssues), every key and
// both directions: no archived row before a live one, and the live rows keep
// the order the same list without archived rows has.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { sortIssues, orderIssues } from '../../src/utils/issues.mjs'
import { groupIssues, sortSheet, SHEET_COLUMNS } from '../../src/utils/issues-view.mjs'

const rows = Array.from({ length: 12 }, (_, k) => {
  const n = k + 1
  const day = String(n).padStart(2, '0')
  return {
    key: `SPL-${n}`, number: n, title: `row ${day}`, status: ['todo', 'wip', 'done'][n % 3], priority: 1 + (n % 5), level: 1 + (n % 3),
    assignee: n % 2 ? '' : `HUM-${n}`, labels: n % 4 ? [] : ['bug'], deadline: n % 2 ? '' : `2026-11-${day}T12:00:00Z`,
    created_at: `2026-10-${day}T10:00:00Z`, updated_at: `2026-12-${day}T10:00:00Z`, archived_at: n % 3 ? '' : '2026-12-20T10:00:00Z',
  }
})
const live = rows.filter((i) => !i.archived_at)

function archivedLast(name, sorted, liveSorted) {
  const first = sorted.findIndex((i) => i.archived_at)
  assert.ok(first >= 0, `${name}: an archived row is listed`)
  assert.ok(sorted.slice(first).every((i) => i.archived_at), `${name}: a live row after an archived one: ${sorted.map((i) => i.key)}`)
  /* CONTROL: inside the live part the order is the one the list without archived rows has */
  assert.deepEqual(sorted.slice(0, first).map((i) => i.key), liveSorted.map((i) => i.key), `${name}: live part`)
}

describe('archived issues always last (SPL-8992)', () => {
  it('sortIssues, every key', () => {
    for (const by of ['priority', 'level', 'deadline', 'updated', 'created']) archivedLast(`sortIssues ${by}`, sortIssues(rows, by), sortIssues(live, by))
  })
  it('the hub paged order (orderIssues), every key, both directions', () => {
    for (const by of ['priority', 'level', 'deadline', 'updated', 'created', 'number', 'title', 'status', 'assignee', 'label', 'default']) {
      for (const dir of ['asc', 'desc']) archivedLast(`orderIssues ${by} ${dir}`, orderIssues(rows, by, dir), orderIssues(live, by, dir))
    }
  })
  it('the sheet sort (sortSheet), every column, both directions, and the default order', () => {
    archivedLast('sortSheet default', sortSheet(rows), sortSheet(live))
    for (const col of SHEET_COLUMNS) {
      for (const dir of ['asc', 'desc']) archivedLast(`sortSheet ${col} ${dir}`, sortSheet(rows, { col, dir }), sortSheet(live, { col, dir }))
    }
  })
  it('groupIssues: the simple list and each status group', () => {
    const f = { includeArchived: true }
    archivedLast('groupIssues none', groupIssues(rows, { sort: 'updated', filter: f, by: 'none' })[0].issues, sortIssues(live, 'updated'))
    for (const g of groupIssues(rows, { sort: 'priority', filter: f })) {
      if (!g.issues.some((i) => i.archived_at)) continue
      archivedLast(`groupIssues ${g.status}`, g.issues, sortIssues(live.filter((i) => i.status === g.status), 'priority'))
    }
  })
})
