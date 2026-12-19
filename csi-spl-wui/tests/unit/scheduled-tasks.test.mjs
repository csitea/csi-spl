// Spec 187 row S8 (SPL-7559): the scheduled tasks' web UI. The cells of
// section 9's S8 row: the editor's required fields per trigger and action
// kind, the summary sentence per trigger kind (cron included), no Instance
// section for an admin outside t1 (D10), the issue and epic entries bind
// key: / epic: (D23), the channel and topic menus carry the item (D21), the
// four templates of section 7 (7.2 with mention_assignee, D22), and the
// mock twin of the routes (9.1.5) that S9's e2e drives.
// Run: node tests/unit/scheduled-tasks.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  TASK_TEMPLATES, bindTaskScope, conditionTerms, emptyTaskForm, instanceSectionShown, issueTaskScope, taskActionsFor, taskBody, taskErrorKey,
  taskForm, taskFormErrors, taskListFilter, taskMayEdit, taskStateKey, taskSummaryParts, taskTemplateForm,
} from '../../src/utils/scheduled-tasks.mjs'
import { rowMenuItems } from '../../src/utils/sidebar-row-menu.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'
import {
  mockDeleteTask, mockInstanceTasks, mockListTasks, mockRunTask, mockSaveTask, mockTaskRuns,
} from '../../src/utils/spool-client-tasks-mock.mjs'

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const src = (p) => readFileSync(join(root, p), 'utf8')
const fields = (f, o) => taskFormErrors(f, o).map(([k]) => k)
const form = (o = {}) => Object.assign(emptyTaskForm('Europe/Helsinki'), { name: 'Nudge', ...o })

describe('the editor: required fields per trigger kind', () => {
  it('a complete daily notify task is savable', () => assert.deepEqual(fields(form({ mentionAssignee: true })), []))
  const cases = [
    ['once', { at: '' }, 'at'],
    ['every_n_minutes', { interval: 5 }, 'interval'],
    ['daily', { atTime: '8:00' }, 'atTime'],
    ['weekly', { weekdays: [] }, 'weekdays'],
    ['monthly', { monthDay: 31 }, 'monthDay'],
    ['cron', { cron: '*/5 * * * MON' }, 'cron'],
    ['event', { on: 'message_new' }, 'on'],
  ]
  for (const [trigger, bad, field] of cases) {
    it(`${trigger} needs ${field}`, () => {
      assert.ok(fields(form({ trigger, mentionAssignee: true, ...bad })).includes(field), trigger)
    })
  }
  it('every_n_minutes takes the floor the instance answers (15, 5.1)', () => {
    assert.ok(!fields(form({ trigger: 'every_n_minutes', interval: 15, mentionAssignee: true })).includes('interval'))
    assert.ok(fields(form({ trigger: 'every_n_minutes', interval: 15, mentionAssignee: true }), { floor: 30 }).includes('interval'))
  })
  it('a name and at most 500 objects', () => {
    assert.ok(fields(form({ name: ' ', mentionAssignee: true })).includes('name'))
    assert.ok(fields(form({ maxObjects: 501, mentionAssignee: true })).includes('maxObjects'))
  })
})

describe('the editor: required fields per action kind', () => {
  const cases = [
    ['move', 'message', { channel: '' }, 'channel'],
    ['label', 'topic', { label: '' }, 'label'],
    ['set_priority', 'issue', { priority: 0 }, 'priority'],
    ['notify', 'issue', { mention: '', mentionAssignee: false }, 'mention'],
    ['agent', 'issue', { prompt: '  ' }, 'prompt'],
  ]
  for (const [action, object, bad, field] of cases) {
    it(`${action} needs ${field}`, () => {
      const f = form({ action, object, ...bad })
      assert.ok(fields(f).includes(field), action)
    })
  }
  it('an action that does not apply to the object type is refused (4.3)', () => {
    assert.deepEqual(taskActionsFor('channel'), ['archive', 'agent'])
    assert.deepEqual(taskActionsFor('message'), ['move', 'archive', 'label', 'notify', 'agent'])
    assert.ok(fields(form({ object: 'channel', action: 'notify', mentionAssignee: true })).includes('action'))
  })
  it('D24 and D3: a member names channels, binds an issue task and never makes a channel task', () => {
    assert.ok(fields(form({ object: 'topic', where: [], action: 'archive' }), { member: true }).includes('where'))
    assert.ok(fields(form({ object: 'issue', query: 'status:wip', mentionAssignee: true }), { member: true }).includes('query'))
    assert.deepEqual(fields(form({ object: 'issue', query: 'epic:SPL-17 status:wip', mentionAssignee: true }), { member: true }), [])
    assert.ok(fields(form({ object: 'channel', action: 'archive' }), { member: true }).includes('object'))
    assert.deepEqual(fields(form({ object: 'topic', where: [], action: 'archive' })), [], 'an admin may make it')
  })
})

describe('the summary sentence per trigger kind', () => {
  const base = { object: 'issue', query: 'status:wip idle:7d', action: 'notify', mentionAssignee: true, atTime: '08:00' }
  const when = (o) => taskSummaryParts(form({ ...base, ...o }), { now: Date.UTC(2026, 10, 2, 0, 0) }).when
  it('once, every n minutes, daily, weekly, monthly, monthly last, event', () => {
    assert.deepEqual(when({ trigger: 'once', at: '2026-12-24T18:00' }), { key: 'tasks.summary.when.once', params: { at: '2026-12-24 18:00', tz: 'Europe/Helsinki' } })
    assert.deepEqual(when({ trigger: 'every_n_minutes', interval: 30 }), { key: 'tasks.summary.when.every_n_minutes', params: { n: 30 } })
    assert.deepEqual(when({ trigger: 'daily' }).params, { time: '08:00', tz: 'Europe/Helsinki' })
    const w = when({ trigger: 'weekly', weekdays: [1, 2, 3, 4, 5] })
    assert.equal(w.key, 'tasks.summary.when.weekly')
    assert.deepEqual(w.days, ['tasks.weekday.mon', 'tasks.weekday.tue', 'tasks.weekday.wed', 'tasks.weekday.thu', 'tasks.weekday.fri'])
    assert.equal(when({ trigger: 'monthly', monthDay: 15 }).key, 'tasks.summary.when.monthly')
    assert.equal(when({ trigger: 'monthly', monthDay: 0 }).key, 'tasks.summary.when.monthly_last')
    assert.equal(when({ trigger: 'event', on: 'issue_changed' }).key, 'tasks.summary.when.event.issue_changed')
  })
  it('cron names the expression, its zone and its next three times (4.2.1)', () => {
    const c = when({ trigger: 'cron', cron: '*/30 8-18 * * 1-5', tz: 'Europe/Helsinki' })
    assert.equal(c.key, 'tasks.summary.when.cron')
    assert.deepEqual(c.params, { cron: '*/30 8-18 * * 1-5', tz: 'Europe/Helsinki' })
    /* 2026-11-02 is a Monday: 08:00, 08:30, 09:00 EET (+2) */
    assert.deepEqual(c.next.map((ms) => new Date(ms).toISOString()), ['2026-11-02T06:00:00.000Z', '2026-11-02T06:30:00.000Z', '2026-11-02T07:00:00.000Z'])
  })
  it('what and does: the object, its channels and query; the action and its argument', () => {
    const s = taskSummaryParts(form({ ...base, trigger: 'weekly' }))
    assert.deepEqual(s.what, { key: 'tasks.summary.what.issue_q', params: { where: '', query: 'status:wip idle:7d' } })
    assert.equal(s.does.key, 'tasks.summary.does.notify_assignees')
    const m = taskSummaryParts(form({ object: 'message', where: ['ops'], query: '', action: 'move', channel: '#archive-bin' }))
    assert.deepEqual(m.what, { key: 'tasks.summary.what.message_in', params: { where: '#ops', query: '' } })
    assert.deepEqual(m.does, { key: 'tasks.summary.does.move', params: { channel: '#archive-bin' } })
  })
  it('every key the parts name is in en.json', () => {
    const en = JSON.parse(src('i18n/locales/en.json'))
    const has = (k) => k.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), en) !== undefined
    for (const o of ['channel', 'topic', 'message']) for (const sfx of ['', '_in', '_q', '_in_q']) assert.ok(has(`tasks.summary.what.${o}${sfx}`), o + sfx)
    for (const k of ['once', 'every_n_minutes', 'daily', 'weekly', 'monthly', 'monthly_last', 'cron']) assert.ok(has(`tasks.summary.when.${k}`), k)
    for (const k of ['move', 'archive', 'label', 'set_priority', 'notify', 'notify_assignees', 'notify_both', 'agent', 'agent_named']) assert.ok(has(`tasks.summary.does.${k}`), k)
  })
})

describe('the wire: form to body and back (9.1.5)', () => {
  it('each spec holds only its kind\'s fields', () => {
    const b = taskBody(form({ trigger: 'weekly', weekdays: [5, 1, 5], atTime: '09:00', object: 'issue', query: 'key:SPL-7', action: 'notify', mentionAssignee: true, mention: 'HUM-2, HUM-2 HUM-3' }))
    assert.deepEqual(b.trigger_spec, { at_time: '09:00', weekdays: [1, 5] })
    assert.deepEqual(b.action_spec, { mention: ['HUM-2', 'HUM-3'], mention_assignee: true })
    assert.deepEqual(b.scope_where, [])
    assert.deepEqual(taskBody(form({ trigger: 'cron', cron: ' 0 9 * * 1 ' })).trigger_spec, { cron: '0 9 * * 1' })
    assert.deepEqual(taskBody(form({ trigger: 'monthly', monthDay: 0 })).trigger_spec, { at_time: '08:00' })
  })
  it('a once task\'s local time is read in its zone', () => {
    const b = taskBody(form({ trigger: 'once', at: '2026-12-24T18:00', tz: 'Europe/Helsinki' }))
    assert.equal(b.trigger_spec.at, '2026-12-24T16:00:00.000Z')
    assert.equal(taskForm({ ...b, task_id: 'x' }).at, '2026-12-24T18:00')
  })
  it('Go zero time in trigger_spec.at does not throw in non-UTC zones (SPL-8537)', () => {
    const f = taskForm({
      task_id: '11111111-1111-4111-8111-111111111111',
      name: 'hourly triage',
      scope_object: 'topic',
      trigger_kind: 'every_n_minutes',
      trigger_spec: { at: '0001-01-01T00:00:00Z', interval_min: 60 },
      tz: 'Europe/Sofia',
      action_kind: 'agent',
      action_spec: { prompt: 'triage' },
    })
    assert.equal(f.trigger, 'every_n_minutes')
    assert.equal(f.interval, 60)
    assert.equal(f.at, '')
    assert.equal(taskForm({ task_id: 'x', trigger_kind: 'once', trigger_spec: { at: '0001-01-01T00:00:00Z' }, tz: 'Europe/Sofia' }).at, '')
  })
  it('an instance body names its workspaces', () => {
    assert.deepEqual(taskBody(form({ tenants: 'ws-a, ws-b' }), { instance: true }).tenants, ['ws-a', 'ws-b'])
    assert.equal('tenants' in taskBody(form()), false)
  })
})

describe('the four templates of section 7 (D8)', () => {
  it('fill the editor as the spec lists them', () => {
    assert.deepEqual(TASK_TEMPLATES, ['channel_digest', 'stale_issues', 'idle_topics', 'weekly_status'])
    const d = taskTemplateForm('channel_digest', { channel: 'ops', prompt: 'P' })
    assert.deepEqual([d.object, d.where, d.query, d.trigger, d.atTime, d.action, d.prompt], ['message', ['ops'], 'after:1d', 'daily', '08:00', 'agent', 'P'])
    const s = taskTemplateForm('stale_issues')
    assert.deepEqual([s.object, s.query, s.trigger, s.weekdays, s.atTime, s.action, s.mentionAssignee], ['issue', 'status:wip idle:7d', 'weekly', [1], '09:00', 'notify', true])
    const i = taskTemplateForm('idle_topics')
    assert.deepEqual([i.object, i.query, i.trigger, i.atTime, i.action], ['topic', 'idle:30d', 'daily', '03:00', 'archive'])
    const w = taskTemplateForm('weekly_status', { prompt: 'W' })
    assert.deepEqual([w.object, w.query, w.trigger, w.weekdays, w.atTime, w.action], ['issue', 'changed:7d', 'weekly', [5], '15:00', 'agent'])
  })
  it('every template fills a savable editor (an agent template with its translated prompt)', () => {
    for (const id of TASK_TEMPLATES) {
      assert.deepEqual(fields(taskTemplateForm(id, { name: id, channel: 'ops', prompt: 'P' })), [], id)
    }
    const en = JSON.parse(src('i18n/locales/en.json'))
    assert.match(en.tasks.template.channel_digest.prompt, /^Summarise the messages of the last day in this channel/)
    assert.match(en.tasks.template.weekly_status.prompt, /^Write a status report of the week from these issues/)
  })
})

describe('the dialog: one per channel, topic, issue and epic (D21, D23)', () => {
  it('the list filter is the object\'s', () => {
    assert.deepEqual(taskListFilter({ kind: 'channel', id: 'ops' }), { channel: 'ops' })
    assert.deepEqual(taskListFilter({ kind: 'epic', id: 'SPL-17' }), { epic: 'SPL-17' })
  })
  it('"New task" binds key: for an issue and epic: for a level-1 row', () => {
    assert.deepEqual(issueTaskScope({ key: 'SPL-7', level: 2 }), { kind: 'issue', id: 'SPL-7', title: 'SPL-7' })
    assert.deepEqual(issueTaskScope({ key: 'SPL-17', top: true }), { kind: 'epic', id: 'SPL-17', title: 'SPL-17' })
    assert.deepEqual(issueTaskScope({ key: 'SPL-18', level: 1 }).kind, 'epic')
    assert.equal(bindTaskScope(emptyTaskForm(), issueTaskScope({ key: 'SPL-7', level: 3 })).query, 'key:SPL-7')
    const e = bindTaskScope(taskTemplateForm('stale_issues'), issueTaskScope({ key: 'SPL-17', top: true }))
    assert.deepEqual([e.object, e.query], ['issue', 'epic:SPL-17 status:wip idle:7d'])
  })
  it('a channel binds where; a topic binds its channel and topic:<task_id>', () => {
    assert.deepEqual(bindTaskScope(emptyTaskForm(), { kind: 'channel', id: 'ops' }).where, ['ops'])
    const t = bindTaskScope(emptyTaskForm(), { kind: 'topic', id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', channel: 'ops' })
    assert.deepEqual([t.object, t.where, t.query], ['topic', ['ops'], 'topic:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'])
    assert.equal(t.action, 'notify', 'notify applies to a topic: kept')
    const m = bindTaskScope(Object.assign(emptyTaskForm(), { object: 'message', action: 'move', channel: 'x' }), { kind: 'topic', id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', channel: 'ops' })
    assert.equal(m.action, 'archive', 'move does not apply to a topic: the first action that does')
  })
  it('the channel row menu and the topic card menu carry the item; the topic one desktop only', () => {
    assert.ok(rowMenuItems(false, { channel: true, tasks: true }).some((i) => i.id === 'scheduled-tasks' && i.labelKey === 'tasks.menu'))
    assert.ok(!rowMenuItems(false, { channel: true }).some((i) => i.id === 'scheduled-tasks'))
    assert.ok(msgMenuItems({ topic: true, tasks: true }).some((i) => i.id === 'topic-tasks'))
    assert.ok(!msgMenuItems({ topic: true, tasks: true, touch: true }).some((i) => i.id === 'topic-tasks'))
  })
  it('the issue and epic menu and the issue header open the one dialog', () => {
    const ctx = src('src/composables/useIssueCtxMenu.ts')
    assert.match(ctx, /items\.push\(\{ id: 'tasks', icon: 'calendar', labelKey: 'tasks\.menu' \}\)/)
    assert.match(ctx, /if \(id === 'tasks'\) \{ closeCtxMenu\(\); tasksDialog\.openIssue\(tg\); return \}/)
    assert.match(src('src/components/IssueDetailActions.vue'), /tasksDialog\.openIssue\(props\.note\)/)
    /* R7 W1: the opener sits in useAddToNote.ts (no home chunk of its own), maps the row (issueTaskScope) and mounts the dialog through a lazy module */
    const dlg = src('src/composables/useAddToNote.ts')
    assert.match(dlg, /export function useScheduledTasksDialog\(\)/)
    assert.match(dlg, /openIssue: \(issue: TaskIssue\) => open\(null, issue\)/)
    assert.match(src('src/utils/scheduled-tasks-mount.ts'), /const s = scope \|\| issueTaskScope\(issue\)/)
    assert.match(dlg, /import\('~\/utils\/scheduled-tasks-mount'\)/)
    assert.match(src('src/components/SidebarRowMenu.vue'), /tasksDialog\.open\(\{ kind: 'channel', id: channelId\.value/)
    assert.match(src('src/components/MessageMenu.vue'), /tasksDialog\.open\(\{ kind: 'topic', id/)
  })
})

describe('rights, states and refusals', () => {
  it('a member writes only their own tasks; an admin every one (D3)', () => {
    assert.equal(taskMayEdit({ owner_id: 'HUM-2' }, { humanId: 'HUM-2' }), true)
    assert.equal(taskMayEdit({ owner_id: 'HUM-3' }, { humanId: 'HUM-2' }), false)
    assert.equal(taskMayEdit({ owner_id: 'HUM-3' }, { humanId: 'HUM-2', admin: true }), true)
  })
  it('the pause reasons and the hub tokens have their keys', () => {
    assert.equal(taskStateKey({ state: 'paused', paused_reason: 'failing' }), 'tasks.state.paused_failing')
    assert.equal(taskStateKey({ state: 'on' }), 'tasks.state.on')
    assert.equal(taskErrorKey({ status: 403, token: 'not_allowed' }), 'tasks.err.hub_not_allowed')
    assert.equal(taskErrorKey(new Error('x')), 'tasks.err.hub_failed')
  })
  it('the conditions write query terms', () => {
    assert.equal(conditionTerms({ from: 'HUM-3', channel: '#ops', file: true, label: 'needs review', idle: '7d' }), 'from:HUM-3 in:#ops has:file label:"needs review" idle:7d')
    assert.equal(conditionTerms({}), '')
  })
})

describe('the Instance section: only for the instance-admin workspace\'s admins (D10)', () => {
  it('shows only on the settings the hub answered', () => {
    assert.equal(instanceSectionShown({ settings: { 'tasks.enabled': true } }), true)
    assert.equal(instanceSectionShown(null), false, 'a 403 not_allowed (an admin of another workspace) answers no body')
    assert.equal(instanceSectionShown({ error: 'not_allowed' }), false)
  })
  it('the mock answers 403 not_allowed unless the e2e plays a t1 admin', () => {
    assert.throws(() => mockInstanceTasks({ me: { id: 'HUM-1' } }, 'settings'), (e) => e.status === 403 && e.token === 'not_allowed')
  })
  it('the section and the page carry it; SPL-7560 holds the usage table', () => {
    assert.match(src('src/components/ScheduledTasksInstance.vue'), /shown\.value = instanceSectionShown\(out\)/)
    assert.match(src('src/components/ScheduledTasksInstance.vue'), /SPL-7560/)
    assert.match(src('src/pages/tenant-settings/scheduled-tasks.vue'), /<ScheduledTasksInstance \/>/)
  })
  it.todo('SPL-7560: the topic and message label chips show the stored labels once a hub read answers them')
})

describe('the mock twin of /v1/tasks (row S9 drives it)', () => {
  const state = () => ({ me: { id: 'HUM-1' }, messages: [] })
  const body = (o = {}) => taskBody(form({ mentionAssignee: true, ...o }))
  it('creates, lists by object, pauses, runs now with a result in #scheduled-runs, and deletes', () => {
    const st = state()
    const a = mockSaveTask(st, '', body({ object: 'issue', query: 'key:SPL-7' }))
    mockSaveTask(st, '', body({ object: 'issue', query: 'epic:SPL-17' }))
    mockSaveTask(st, '', body({ object: 'topic', where: ['ops'], query: 'topic:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', action: 'archive' }))
    assert.equal(mockListTasks(st).tasks.length, 3)
    assert.deepEqual(mockListTasks(st, { issue: 'spl-7' }).tasks.map((t) => t.task_id), [a.task_id])
    assert.equal(mockListTasks(st, { epic: 'SPL-17' }).tasks.length, 1)
    assert.equal(mockListTasks(st, { channel: 'ops' }).tasks.length, 1)
    assert.equal(mockListTasks(st, { topic: 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA' }).tasks.length, 1)
    assert.equal(mockSaveTask(st, a.task_id, { ...body({ object: 'issue', query: 'key:SPL-7' }), state: 'paused' }).paused_reason, 'by_person')
    const run = mockRunTask(st, a.task_id)
    assert.equal(mockTaskRuns(st, a.task_id).runs[0].run_id, run.run_id)
    const post = st.messages.find((m) => m.msg_id === run.result_msg_id)
    assert.equal(post.channel, 'scheduled-runs')
    assert.equal(post.from, 'HUB-0')
    mockDeleteTask(st, a.task_id)
    assert.equal(mockListTasks(st).tasks.length, 2)
  })
  it('refuses as the hub: notify on channels, a nameless task', () => {
    assert.throws(() => mockSaveTask(state(), '', body({ object: 'channel', action: 'notify' })), (e) => e.token === 'bad_task')
    assert.throws(() => mockSaveTask(state(), '', body({ name: '' })), (e) => e.token === 'bad_task' && e.field === 'name')
  })
})
