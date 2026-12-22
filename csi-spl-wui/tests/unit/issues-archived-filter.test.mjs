// SPL-7077 (owner HUM-10, t1 327bbab9): Issues view per epic — Status filter
// gains 10-archived and non-archived; All by default includes archived issues
// per epic. Default (non-epic) calls keep omitting archived rows.
//
// Run: node --test tests/unit/issues-archived-filter.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { createMockIssues, issueQuery, matchIssue, normalizeIssue } from '../../src/utils/issues.mjs'
import { MOCK_DEFAULT_TOPIC } from '../../src/utils/issue-discussions.mjs'
import { applyIssueFrame, sortSheet, statusHintKey, statusLabel } from '../../src/utils/issues-view.mjs'
import { importTs } from './lib/load-ts.mjs'

const { listStateFromQuery, listStateQuery } = await importTs('src/utils/issues-list-url.ts')
const LINK = { discussions: [MOCK_DEFAULT_TOPIC] }

describe('SPL-7077: per-epic archived issues, 10-archived and non-archived', () => {
  it('mock hub: include_archived=1 returns live + archived (never deleted); default omits archived', () => {
    let t = 0
    const now = () => new Date(Date.UTC(2026, 11, 3, 12, 0, t++)).toISOString()
    const hub = createMockIssues({ me: 'HUM-1', now })
    const liveTodo = hub.create({ ...LINK, title: 'Open work', epic: 'SPL-1', status: 'todo' }).issue
    const toArchive = hub.create({ ...LINK, title: 'Archived done', epic: 'SPL-1', status: 'done' }).issue
    const toDelete = hub.create({ ...LINK, title: 'Deleted row', epic: 'SPL-1', status: 'todo' }).issue
    hub.archive(toArchive.key)
    hub.remove(toDelete.key)

    // Default call (no include_archived, no status=archived): omits archived and deleted
    const def = hub.list('kind=issue&epic=SPL-1')
    assert.deepEqual(def.issues.map((i) => i.key), [liveTodo.key])

    // All per epic (include_archived=1): returns live AND archived, never deleted
    const allEpic = hub.list('kind=issue&epic=SPL-1&include_archived=1')
    assert.deepEqual(allEpic.issues.map((i) => i.key).sort(), [liveTodo.key, toArchive.key].sort())
    const archRow = allEpic.issues.find((i) => i.key === toArchive.key)
    const liveRow = allEpic.issues.find((i) => i.key === liveTodo.key)
    assert.ok(archRow && archRow.archived_at, 'archived row must carry archived_at')
    assert.equal(liveRow.archived_at, '')
    assert.equal(allEpic.counts.archived, 1)

    // 10-archived filter: only archived rows
    const onlyArch = hub.list('kind=issue&epic=SPL-1&status=archived')
    assert.deepEqual(onlyArch.issues.map((i) => i.key), [toArchive.key])
    const onlyArchAlias = hub.list('kind=issue&epic=SPL-1&status=10-archived')
    assert.deepEqual(onlyArchAlias.issues.map((i) => i.key), [toArchive.key])

    // non-archived filter: only live rows
    const nonArch = hub.list('kind=issue&epic=SPL-1&status=non-archived')
    assert.deepEqual(nonArch.issues.map((i) => i.key), [liveTodo.key])

    // status=done excludes archived rows that happened to be done
    const onlyDone = hub.list('kind=issue&epic=SPL-1&status=done')
    assert.deepEqual(onlyDone.issues.map((i) => i.key), [])

    // epics summary stays live-only
    const ep = allEpic.epics.find((e) => e.key === 'SPL-1')
    assert.equal(ep.total, 1)

    // get with includeArchived reads an archived issue; default stays 404
    assert.throws(() => hub.get(toArchive.key), (e) => e.status === 404)
    const opened = hub.get(toArchive.key, { includeArchived: true }).issue
    assert.equal(opened.key, toArchive.key)
    assert.ok(opened.archived_at)
  })

  it('matchIssue + issueQuery + statusLabel + sortSheet handle archived and non-archived', async () => {
    const live = normalizeIssue({ key: 'SPL-2', number: 2, title: 'Live', status: 'done', epic: 'SPL-1' })
    const arch = normalizeIssue({ key: 'SPL-3', number: 3, title: 'Arch', status: 'done', epic: 'SPL-1', archived_at: '2026-12-03T12:00:00Z' })
    assert.equal(arch.archived_at, '2026-12-03T12:00:00Z')
    assert.equal(live.archived_at, '')

    // Default matchIssue hides archived unless includeArchived or status includes archived
    assert.equal(matchIssue(arch, { epic: ['SPL-1'] }), false)
    assert.equal(matchIssue(arch, { epic: ['SPL-1'], includeArchived: true }), true)
    assert.equal(matchIssue(live, { epic: ['SPL-1'], includeArchived: true }), true)
    assert.equal(matchIssue(arch, { status: ['archived'] }), true)
    assert.equal(matchIssue(arch, { status: ['10-archived'] }), true)
    assert.equal(matchIssue(live, { status: ['archived'] }), false)
    assert.equal(matchIssue(arch, { status: ['non-archived'], includeArchived: true }), false)
    assert.equal(matchIssue(live, { status: ['non-archived'] }), true)
    assert.equal(matchIssue(arch, { status: ['done'], includeArchived: true }), false)

    assert.equal(issueQuery({ epic: ['SPL-1'], includeArchived: true }), 'epic=SPL-1&include_archived=1')
    // spool-client-lazy.mjs issueQuery copy must agree (sends include_archived=1 and maps 10-archived -> archived)
    const { createSpoolClient } = await import('../../src/utils/spool-client.mjs')
    const urls = []
    const client = createSpoolClient({
      mock: false, base: 'https://h', token: 'tok',
      fetchFn: async (u) => { urls.push(String(u)); return { ok: true, status: 200, headers: { get: () => 'application/json' }, json: async () => ({ issues: [] }), text: async () => '{}' } },
    })
    await client.listIssues({ filter: { kind: 'issue', epic: ['SPL-1'], includeArchived: true } })
    await client.listIssues({ filter: { kind: 'issue', epic: ['SPL-1'], status: ['10-archived'] } })
    assert.equal(new URL(urls[0]).searchParams.get('include_archived'), '1')
    assert.equal(new URL(urls[1]).searchParams.get('status'), 'archived')
    assert.equal(issueQuery({ epic: ['SPL-1'], status: ['10-archived'] }), 'epic=SPL-1&status=archived')
    assert.equal(issueQuery({ epic: ['SPL-1'], status: ['non-archived'] }), 'epic=SPL-1&status=non-archived')

    assert.equal(statusLabel('archived'), '10-archived')
    assert.equal(statusHintKey('archived'), 'issues.status_hint.archived')
    assert.deepEqual(sortSheet([arch, live], { col: 'status', dir: 'asc' }).map((i) => i.key), ['SPL-2', 'SPL-3'])
    // SPL-8992 (owner msg fa4319c9): archived stays last in the descending sort too
    assert.deepEqual(sortSheet([live, arch], { col: 'status', dir: 'desc' }).map((i) => i.key), ['SPL-2', 'SPL-3'])
  })

  it('applyIssueFrame keeps archived row marked when keepArchived is true, drops by default', () => {
    const base = [normalizeIssue({ key: 'SPL-2', number: 2, title: 'A', status: 'done', epic: 'SPL-1' })]
    const frame = { type: 'issue', op: 'archive', issue: { key: 'SPL-2', number: 2, title: 'A', status: 'done', epic: 'SPL-1', archived_at: '2026-12-03T12:00:00Z' }, descendants: [] }
    assert.equal(applyIssueFrame(base, frame).length, 0)
    const kept = applyIssueFrame(base, frame, { keepArchived: true })
    assert.equal(kept.length, 1)
    assert.equal(kept[0].archived_at, '2026-12-03T12:00:00Z')
    // delete always drops even with keepArchived
    assert.equal(applyIssueFrame(base, { ...frame, op: 'delete' }, { keepArchived: true }).length, 0)
  })

  it('URL state accepts archived, 10-archived, non-archived and fold=archived per epic only', () => {
    assert.equal(listStateFromQuery({ epic: 'SPL-1', status: 'archived' }).status, 'archived')
    assert.equal(listStateFromQuery({ epic: 'SPL-1', status: '10-archived' }).status, 'archived')
    assert.equal(listStateFromQuery({ epic: 'SPL-1', status: 'non-archived' }).status, 'non-archived')
    assert.deepEqual(listStateFromQuery({ epic: 'SPL-1', fold: 'diss,archived' }).fold, ['diss', 'archived'])
    assert.deepEqual(listStateQuery({ status: 'archived', fold: ['diss', 'archived'] }, { epic: 'SPL-1' }), { epic: 'SPL-1', status: 'archived', fold: 'diss,archived' })
    // Without epic: ignored as unknown
    assert.equal(listStateFromQuery({ status: 'archived' }).status, '')
    assert.equal(listStateFromQuery({ status: 'non-archived' }).status, '')
    assert.deepEqual(listStateFromQuery({ fold: 'diss,archived' }).fold, ['diss'])
  })

  it('help page names 10-archived and every locale defines the new keys', () => {
    const help = readFileSync(new URL('../../src/public/help-md/issues.md', import.meta.url), 'utf8')
    assert.match(help, /10-archived/)
    const dir = new URL('../../i18n/locales/', import.meta.url)
    const files = readdirSync(dir).filter((f) => f.endsWith('.json'))
    assert.ok(files.length >= 19)
    for (const f of files) {
      const data = JSON.parse(readFileSync(new URL(f, dir), 'utf8'))
      assert.ok(data.issues?.status_hint?.archived, `${f}: missing issues.status_hint.archived`)
      assert.ok(data.issues?.filter_non_archived, `${f}: missing issues.filter_non_archived`)
      assert.ok(data.issues?.filter_non_archived_hint, `${f}: missing issues.filter_non_archived_hint`)
      assert.ok(data.issues?.archived_badge, `${f}: missing issues.archived_badge`)
    }
  })
})
