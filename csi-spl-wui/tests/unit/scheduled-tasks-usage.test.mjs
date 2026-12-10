// Spec 187 row S8b (SPL-7668): the hub reads of SPL-7560 wired into the web
// UI. The Instance view's usage table maps GET /v1/operator/task-usage
// (instance row first, each count next to its cap, `full` = the runner's
// n >= cap), a failed or foreign answer maps to null (the "could not be
// read" line), and a topic's or a message's stored labels map from GET
// /v1/{topics|messages}/{id}/labels. The mock twin answers both reads in the
// hub's shapes, and a label PUT / DELETE shows in the next read.
// Run: node tests/unit/scheduled-tasks-usage.test.mjs
import { describe, it, beforeEach } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { objectLabelIds, taskUsageRows } from '../../src/utils/scheduled-tasks.mjs'
import { mockInstanceTasks, mockObjectLabels, mockRunTask, mockSaveTask, mockSetObjectLabel } from '../../src/utils/spool-client-tasks-mock.mjs'

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const src = (p) => readFileSync(join(root, p), 'utf8')

const store = new Map()
globalThis.localStorage = {
  getItem: (k) => (store.has(k) ? store.get(k) : null),
  setItem: (k, v) => store.set(k, String(v)),
  removeItem: (k) => store.delete(k),
}

const HUB = {
  day_start: '2026-12-10T00:00:00Z', month_start: '2026-12-01T00:00:00Z',
  instance: { enabled: true, tasks: 2, max_tasks: 100, runs_today: 3, runs_per_day: 50, tokens_month: 1200, tokens_per_month: 500000 },
  workspaces: [
    { tenant: 't1', enabled: true, tasks: 4, max_tasks: 100, runs_today: 50, runs_per_day: 50, tokens_month: 0, tokens_per_month: 500000 },
    { tenant: 'acme', enabled: false, tasks: 0, max_tasks: 100, runs_today: 0, runs_per_day: 10, tokens_month: 9000, tokens_per_month: 8000 },
  ],
}

describe('taskUsageRows: the Instance usage table (6.2, SPL-7560)', () => {
  it('the instance row first, then the workspaces in the hub order', () => {
    const rows = taskUsageRows(HUB)
    assert.deepEqual(rows.map((r) => [r.instance, r.tenant]), [[true, ''], [false, 't1'], [false, 'acme']])
  })
  it('each count sits next to its cap', () => {
    const [inst, t1] = taskUsageRows(HUB)
    assert.deepEqual(inst.tasks, { n: 2, cap: 100, full: false })
    assert.deepEqual(inst.runs, { n: 3, cap: 50, full: false })
    assert.deepEqual(inst.tokens, { n: 1200, cap: 500000, full: false })
    assert.deepEqual(t1.runs, { n: 50, cap: 50, full: true }, 'n >= cap is full, as the runner refuses at claim')
  })
  it('over the cap is full; enabled false is carried', () => {
    const acme = taskUsageRows(HUB)[2]
    assert.equal(acme.tokens.full, true)
    assert.equal(acme.enabled, false)
  })
  it('no live workspace and no instance row: [] (the "no usage" line)', () => assert.deepEqual(taskUsageRows({ workspaces: [] }), []))
  it('a failed or foreign answer is null (the "could not be read" line), never a blank', () => {
    for (const a of [null, undefined, '', 'x', 42, {}, { workspaces: 'no' }, { error: 'not_allowed' }]) assert.equal(taskUsageRows(a), null, JSON.stringify(a))
  })
  it('a bad number reads as 0, a row with no tenant is left out', () => {
    const rows = taskUsageRows({ workspaces: [{ tenant: 'w', tasks: -1, runs_today: 'x', max_tasks: null }, { tasks: 3 }] })
    assert.equal(rows.length, 1)
    assert.deepEqual(rows[0].tasks, { n: 0, cap: 0, full: true })
  })
})

describe('objectLabelIds: the stored labels of a topic or a message (4.3.1, SPL-7560)', () => {
  it('the ids, unique and sorted', () => assert.deepEqual(objectLabelIds({ labels: ['urgent', 'bug', 'bug'] }), ['bug', 'urgent']))
  it('[] for none or another shape', () => {
    for (const a of [{ labels: [] }, null, {}, { labels: 'bug' }, { labels: [1, '', null] }]) assert.deepEqual(objectLabelIds(a), [], JSON.stringify(a))
  })
})

describe('the mock twin of the two reads', () => {
  beforeEach(() => store.clear())
  it('a label PUT shows in the next read, a DELETE leaves it out (add/remove start from the truth)', () => {
    const state = {}
    assert.deepEqual(mockObjectLabels(state, 'topic', 'T1'), { labels: [] })
    mockSetObjectLabel(state, 'topic', 'T1', 'urgent', true)
    mockSetObjectLabel(state, 'topic', 'T1', 'bug', true)
    mockSetObjectLabel(state, 'message', 'T1', 'other', true)
    assert.deepEqual(mockObjectLabels(state, 'topic', 'T1'), { labels: ['bug', 'urgent'] })
    mockSetObjectLabel(state, 'topic', 'T1', 'urgent', false)
    assert.deepEqual(objectLabelIds(mockObjectLabels(state, 'topic', 'T1')), ['bug'])
    assert.deepEqual(objectLabelIds(mockObjectLabels(state, 'message', 'T1')), ['other'])
  })
  it('usage: 403 outside t1, as every instance route', () => {
    assert.throws(() => mockInstanceTasks({}, 'usage'), (e) => e.status === 403 && e.token === 'not_allowed')
  })
  it('usage: the mock workspace counts its tasks and runs today next to the caps, lowered by its override', () => {
    store.set('spool.mock.instance-admin', 'true')
    const state = { me: { id: 'HUM-1' }, messages: [] }
    mockInstanceTasks(state, 'put-settings', { 'tasks.overrides': { mock: { runs_per_day: 7 } } })
    const t = mockSaveTask(state, '', { name: 'n', scope_object: 'topic', scope_where: ['general'], scope_query: '', trigger_kind: 'daily', trigger_spec: { at: '08:00' }, action_kind: 'archive', action_spec: {} })
    mockRunTask(state, t.task_id)
    const rows = taskUsageRows(mockInstanceTasks(state, 'usage'))
    assert.deepEqual(rows.map((r) => r.tenant), ['', 'mock'])
    assert.deepEqual(rows[1].tasks, { n: 1, cap: 100, full: false })
    assert.deepEqual(rows[1].runs, { n: 1, cap: 7, full: false })
    assert.deepEqual(rows[1].tokens, { n: 0, cap: 500000, full: false })
  })
  it('usage: an instance override may RAISE a workspace cap above the default, as the hub\'s caps() does', () => {
    store.set('spool.mock.instance-admin', 'true')
    const state = { me: { id: 'HUM-1' }, messages: [] }
    mockInstanceTasks(state, 'put-settings', { 'tasks.overrides': { mock: { runs_per_day: 80, tokens_per_month: 900000 } } })
    const rows = taskUsageRows(mockInstanceTasks(state, 'usage'))
    assert.equal(rows[1].runs.cap, 80)
    assert.equal(rows[1].tokens.cap, 900000)
  })
  it('usage: the e2e fail hook makes the read fail', () => {
    store.set('spool.mock.instance-admin', 'true')
    store.set('spool.mock.task-usage-fail', 'true')
    assert.throws(() => mockInstanceTasks({}, 'usage'), (e) => e.status === 500)
  })
})

describe('the client wires both reads', () => {
  const lazy = src('src/utils/spool-client-lazy.mjs')
  it("tasks('instance', 'usage') reads GET /v1/operator/task-usage", () => assert.match(lazy, /op === 'usage'\) return ctx\.live\(`\$\{base\}-usage`\)/))
  it("tasks('labels', kind, id) reads GET /v1/{topics|messages}/{id}/labels", () => {
    assert.match(lazy, /labels: getObjectLabels/)
    assert.match(lazy, /async function getObjectLabels\(ctx, kind, id\) \{[^}]*ctx\.live\(labelsPath\(kind, id\)\)/s)
  })
  it('the Instance view shows the usage table and reads it again after a save', () => {
    const v = src('src/components/ScheduledTasksInstance.vue')
    assert.match(v, /<ScheduledTasksUsage ref="usage" \/>/)
    assert.match(v, /usage\.value\?\.load\(\)/)
  })
})
