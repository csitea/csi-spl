/**
 * Spec 187 row S8 (SPL-7559): the mock tenant's answers to the scheduled
 * task routes (9.1.5) and the instance's (5.1), for lde and the e2e bundle
 * (row S9). spool-client-lazy.mjs imports it only when the mock calls one.
 * It keeps the hub's shapes and its refusals a test can reach:
 *
 *   e2e hook `spool.mock.tasks`           seed tasks (the GET shape) on first use
 *   e2e hook `spool.mock.instance-admin`  true: the viewer is an admin of the
 *                                         instance-admin workspace (t1), so the
 *                                         instance routes answer; else 403
 *                                         not_allowed, as for any other admin
 *
 * A run now writes one `ok` run and posts its result as a HUB-0 reply in the
 * task's topic in #scheduled-runs (6.1, D12), as the hub's runner does.
 */
import { storageGetJson } from './prefs.mjs'

const RUNS_CHANNEL = 'scheduled-runs'
const OBJECTS = ['channel', 'topic', 'message', 'issue']

const refuse = (status, token, field = '') => Object.assign(new Error(token), { status, token, field })
const uuid = () => (typeof crypto !== 'undefined' && crypto.randomUUID ? crypto.randomUUID() : `t-${Date.now()}-${Math.random().toString(16).slice(2)}`)

function tasksOf(state) {
  if (!state.schedTasks) {
    const seed = storageGetJson('spool.mock.tasks', null)
    state.schedTasks = Array.isArray(seed) ? seed.map((t) => ({ level: 'workspace', state: 'on', paused_reason: '', ...t })) : []
    state.schedRuns = {}
  }
  return state.schedTasks
}

function runsOf(state, id) {
  tasksOf(state)
  state.schedRuns[id] ||= []
  return state.schedRuns[id]
}

/** The positive leaves of a query the list filters on: topic:, key:, epic: (case as the hub folds them). */
function hasLeaf(query, op, value) {
  const want = op === 'topic' ? value.toLowerCase() : value.toUpperCase()
  return String(query || '').split(/\s+/).some((w) => {
    const [o, v] = w.split(':')
    if (o !== op || v === undefined) return false
    return (op === 'topic' ? v.toLowerCase() : v.toUpperCase()) === want
  })
}

/** GET /v1/tasks with ?channel=, ?topic=, ?issue=, ?epic= */
export function mockListTasks(state, filter = {}) {
  const f = filter || {}
  const ch = String(f.channel || '').replace(/^#/, '')
  const keep = (t) => (!ch || (t.scope_where || []).includes(ch)) &&
    (!f.topic || hasLeaf(t.scope_query, 'topic', String(f.topic))) &&
    (!f.issue || hasLeaf(t.scope_query, 'key', String(f.issue))) &&
    (!f.epic || hasLeaf(t.scope_query, 'epic', String(f.epic)))
  return { tasks: tasksOf(state).filter(keep).map((t) => ({ ...t })) }
}

function checkBody(b) {
  if (!b || typeof b !== 'object') throw refuse(400, 'bad_json')
  const name = String(b.name || '').trim()
  if (!name || name.length > 120) throw refuse(400, 'bad_task', 'name')
  if (!OBJECTS.includes(b.scope_object)) throw refuse(400, 'bad_task', 'scope_object')
  if (b.action_kind === 'notify' && b.scope_object === 'channel') throw refuse(400, 'bad_task', 'action_kind')
  if (/\bnot_a_query:/.test(String(b.scope_query || ''))) throw refuse(400, 'bad_query')
}

function taskRow(state, id, b, old) {
  const now = new Date().toISOString()
  const keys = ['name', 'template', 'scope_object', 'scope_where', 'scope_query', 'max_objects', 'trigger_kind', 'trigger_spec', 'tz', 'action_kind', 'action_spec']
  const row = { ...(old || { task_id: id, level: 'workspace', owner_id: state.me.id, created_by: state.me.id, created_at: now, fail_streak: 0, paused_reason: '' }) }
  for (const k of keys) if (b[k] !== undefined) row[k] = b[k]
  row.state = b.state === 'paused' ? 'paused' : (b.state === 'on' || !old ? 'on' : row.state)
  row.paused_reason = row.state === 'paused' ? (old && old.state === 'paused' ? old.paused_reason : 'by_person') : ''
  row.next_due_at = row.state === 'on' && row.trigger_kind !== 'event' ? new Date(Date.now() + 3600000).toISOString() : null
  row.updated_at = now
  if (b.tenants !== undefined) row.tenants = b.tenants
  return row
}

/** POST /v1/tasks (id '') or PUT /v1/tasks/{id} */
export function mockSaveTask(state, id, body) {
  checkBody(body)
  const list = tasksOf(state)
  if (!id) {
    const row = taskRow(state, uuid(), body, null)
    list.push(row)
    return { ...row }
  }
  const at = list.findIndex((t) => t.task_id === id)
  if (at < 0) throw refuse(404, 'not_found')
  list[at] = taskRow(state, id, body, list[at])
  return { ...list[at] }
}

/** DELETE /v1/tasks/{id} */
export function mockDeleteTask(state, id) {
  const list = tasksOf(state)
  const at = list.findIndex((t) => t.task_id === id)
  if (at < 0) throw refuse(404, 'not_found')
  list.splice(at, 1)
  return null
}

/** The task's one topic in #scheduled-runs (6.1, D12): a stable id per task. */
function runsTopic(id) {
  return `5c4ed000-0000-4000-8000-${String(id).replace(/[^0-9a-f]/gi, '').slice(-12).padStart(12, '0')}`
}

function postResult(state, task, run) {
  if (!Array.isArray(state.messages)) return ''
  const topic = runsTopic(task.task_id)
  const first = !state.messages.some((m) => m.task_id === topic)
  const msg = {
    msg_id: uuid(), task_id: topic, ts: run.ended_at, received_at: run.ended_at, from: 'HUB-0', from_box: 'box-wui', to: '@channel', kind: 'note',
    body: first ? `**${task.name}**` : `${task.name}: ${run.outcome}, ${run.matched} / ${run.acted}`, channel: RUNS_CHANNEL, is_parent: first ? 1 : 0,
  }
  state.messages.push(msg)
  return msg.msg_id
}

/** POST /v1/tasks/{id}/run: one `ok` run, its result in #scheduled-runs */
export function mockRunTask(state, id) {
  const task = tasksOf(state).find((t) => t.task_id === id)
  if (!task) throw refuse(404, 'not_found')
  const at = new Date().toISOString()
  const run = { run_id: uuid(), task_id: id, level: 'workspace', cause: at, chain: [], started_at: at, ended_at: at, outcome: 'ok',
    matched: 1, acted: 1, failures: [], error: '', tokens: 0, agent_id: task.action_kind === 'agent' ? String(task.action_spec?.agent || '') : '', result_msg_id: '' }
  run.result_msg_id = postResult(state, task, run)
  runsOf(state, id).unshift(run)
  return { ...run }
}

/** GET /v1/tasks/{id}/runs */
export function mockTaskRuns(state, id) {
  if (!tasksOf(state).some((t) => t.task_id === id)) throw refuse(404, 'not_found')
  return { task_id: id, runs: runsOf(state, id).slice() }
}

/** GET /v1/tasks/preview: messages and topics of the named channels, issues 0 (the mock keeps none here) */
export function mockPreviewTask(state, { object, where }) {
  if (!OBJECTS.includes(object)) throw refuse(400, 'bad_task', 'scope_object')
  const msgs = Array.isArray(state.messages) ? state.messages : []
  const inWhere = (m) => m.channel && (!where || !where.length || where.includes(m.channel))
  const n = object === 'message' ? msgs.filter(inWhere).length : object === 'topic' ? msgs.filter((m) => inWhere(m) && m.is_parent === 1).length : 0
  return { count: n, more: false }
}

const INSTANCE_DEFAULTS = {
  'tasks.enabled': true, 'tasks.runs_per_day.default': 50, 'tasks.tokens_per_month.default': 500000, 'tasks.overrides': {},
  'tasks.instance.runs_per_day': 50, 'tasks.instance.tokens_per_month': 500000, 'tasks.max_per_workspace': 100, 'tasks.min_interval_min': 15,
  'tasks.max_chain_depth': 3, 'tasks.allowed_actions': ['move', 'archive', 'label', 'set_priority', 'notify', 'agent'], 'tasks.agent_run_timeout_min': 30, 'tasks.history_days': 90,
}

function instanceState(state) {
  state.schedInstance ||= { settings: structuredClone(INSTANCE_DEFAULTS), tasks: [] }
  return state.schedInstance
}

function instanceSave(state, id, b) {
  checkBody(b)
  const inst = instanceState(state)
  const old = id ? inst.tasks.find((t) => t.task_id === id) : null
  if (id && !old) throw refuse(404, 'not_found')
  const row = { ...taskRow(state, id || uuid(), b, old), level: 'instance', owner_id: 'HUB-0', tenants: Array.isArray(b.tenants) ? b.tenants : (old ? old.tenants : []) }
  if (old) inst.tasks.splice(inst.tasks.indexOf(old), 1, row)
  else inst.tasks.push(row)
  return { ...row }
}

/** The instance routes (5.1): 403 not_allowed unless the e2e hook plays a t1 admin. */
export function mockInstanceTasks(state, op, a, b) {
  if (storageGetJson('spool.mock.instance-admin', false) !== true) throw refuse(403, 'not_allowed')
  const inst = instanceState(state)
  if (op === 'settings') return { settings: structuredClone(inst.settings) }
  if (op === 'put-settings') {
    for (const [k, v] of Object.entries(a || {})) {
      if (!(k in INSTANCE_DEFAULTS)) throw refuse(400, 'bad_setting')
      inst.settings[k] = v === null ? structuredClone(INSTANCE_DEFAULTS[k]) : v
    }
    return { settings: structuredClone(inst.settings) }
  }
  if (op === 'tasks') return { tasks: inst.tasks.map((t) => ({ ...t })) }
  if (op === 'save') return instanceSave(state, a, b)
  if (op === 'delete') { inst.tasks = inst.tasks.filter((t) => t.task_id !== a); return null }
  if (op === 'runs') return { runs: [] }
  if (op === 'usage') return mockTaskUsage(state, inst.settings)
  throw refuse(400, 'bad_json')
}

const MOCK_TENANT = 'mock'

/**
 * GET /v1/operator/task-usage (SPL-7560): the instance tasks' own row and the
 * mock workspace's, counted from the mock's tasks and today's runs (UTC), its
 * caps the 5.1 defaults replaced by its tasks.overrides row (which may raise
 * or lower them), as the hub's taskInstanceValues.caps does. Tokens: the mock keeps no agent runs, so 0 (as the
 * hub on a store without them). e2e hook `spool.mock.task-usage-fail` true:
 * the read fails (500), so the view's "could not be read" line shows.
 */
function mockTaskUsage(state, st) {
  if (storageGetJson('spool.mock.task-usage-fail', false) === true) throw refuse(500, 'internal')
  const day = new Date().toISOString().slice(0, 10)
  const tasks = tasksOf(state)
  const runsToday = tasks.reduce((n, t) => n + runsOf(state, t.task_id).filter((r) => String(r.started_at || '').slice(0, 10) === day).length, 0)
  const ov = (st['tasks.overrides'] || {})[MOCK_TENANT] || {}
  const cap = (def, o) => (typeof o === 'number' ? o : def)
  const enabled = st['tasks.enabled'] === true
  const ws = {
    tenant: MOCK_TENANT, enabled, tasks: tasks.length, max_tasks: st['tasks.max_per_workspace'], runs_today: runsToday,
    runs_per_day: cap(st['tasks.runs_per_day.default'], ov.runs_per_day), tokens_month: 0, tokens_per_month: cap(st['tasks.tokens_per_month.default'], ov.tokens_per_month),
  }
  const inst = {
    enabled, tasks: instanceState(state).tasks.length, max_tasks: st['tasks.max_per_workspace'], runs_today: 0,
    runs_per_day: st['tasks.instance.runs_per_day'], tokens_month: 0, tokens_per_month: st['tasks.instance.tokens_per_month'],
  }
  const now = new Date()
  return {
    day_start: `${day}T00:00:00Z`, month_start: new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)).toISOString(),
    instance: inst, workspaces: [ws],
  }
}

/** PUT / DELETE /v1/{topics|messages}/{id}/labels/{label_id}: 204, idempotent */
export function mockSetObjectLabel(state, kind, id, labelId, on) {
  state.objectLabels ||= {}
  const key = `${kind}:${id}`
  const set = new Set(state.objectLabels[key] || [])
  if (on) set.add(String(labelId))
  else set.delete(String(labelId))
  if (set.size > 20) throw refuse(400, 'bad_label')
  state.objectLabels[key] = [...set]
  return null
}

/** GET /v1/{topics|messages}/{id}/labels (SPL-7560): {labels} sorted, [] for none */
export function mockObjectLabels(state, kind, id) {
  const got = (state.objectLabels || {})[`${kind}:${id}`] || []
  return { labels: [...got].sort() }
}
