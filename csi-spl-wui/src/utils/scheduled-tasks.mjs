/**
 * Spec 187 row S8 (SPL-7559): the scheduled tasks' web UI logic, kept out of
 * the components so node tests read it. The wire is 9.1.5's: GET/POST
 * /v1/tasks, PUT/DELETE /v1/tasks/{id}, POST /v1/tasks/{id}/run, GET
 * /v1/tasks/{id}/runs, GET /v1/tasks/preview (csi-spl-api hub/tasks_routes.go),
 * and the instance's /v1/operator/task* (hub/operator_tasks.go).
 *
 *   emptyTaskForm / taskForm / taskBody  the editor's form to and from the wire
 *   taskFormErrors                       the required fields per trigger and action kind (6.3)
 *   taskSummaryParts                     the summary sentence's three parts (6.3 step 4)
 *   taskTemplateForm                     the four templates of section 7 (D8, D22)
 *   bindTaskScope / taskListFilter       the dialog's object: channel, topic (D21), issue, epic (D23)
 *
 * Every word is a translation key under `tasks.` (developer guide 2.7).
 */
import { cronNextTimes, parseCron, zoneCivil, zoneInstant } from './task-cron.mjs'

/** The editor's form, which its When and What steps inject (R7 W1: no defineModel, whose useModel
    would join the shared vue chunk every page preloads). */
export const SCHED_TASK_FORM = 'sched-task-form'

/** @typedef {import('./scheduled-tasks').TaskForm} TaskForm */
/** @typedef {import('./scheduled-tasks').TaskScope} TaskScope */
/** @typedef {import('./scheduled-tasks').TaskSummaryPart} TaskSummaryPart */

export const TASK_OBJECTS = ['channel', 'topic', 'message', 'issue']
/** the five schedule kinds first, then the event; cron sits under Advanced (4.2.1) */
export const TASK_TRIGGERS = ['once', 'every_n_minutes', 'daily', 'weekly', 'monthly', 'event']
export const TASK_ACTIONS = ['move', 'archive', 'label', 'set_priority', 'notify', 'agent']
export const TASK_TEMPLATES = ['channel_digest', 'stale_issues', 'idle_topics', 'weekly_status']
export const TASK_NAME_MAX = 120
export const TASK_PROMPT_MAX = 4000
export const TASK_MAX_OBJECTS = 500
export const TASK_INTERVAL_MAX = 10080
/** the instance's tasks.min_interval_min default (5.1); the hub answers the one in force */
export const TASK_INTERVAL_FLOOR = 15

/** 4.3: the objects each action applies to */
const ACTION_OBJECTS = {
  move: ['message'],
  archive: ['message', 'topic', 'issue', 'channel'],
  label: ['issue', 'topic', 'message'],
  set_priority: ['topic', 'issue'],
  notify: ['topic', 'message', 'issue'],
  agent: ['channel', 'topic', 'message', 'issue'],
}

/** 4.2: the events an object type fires */
const OBJECT_EVENTS = { channel: [], topic: ['topic_new'], message: ['message_new'], issue: ['issue_new', 'issue_changed'] }

const CLOCK = /^([01][0-9]|2[0-3]):[0-5][0-9]$/
const LOCAL_AT = /^\d{4}-\d{2}-\d{2}T([01][0-9]|2[0-3]):[0-5][0-9]$/

/** @param {string} object */
export function taskActionsFor(object) {
  return TASK_ACTIONS.filter((a) => (ACTION_OBJECTS[a] || []).includes(object))
}

/** @param {string} object */
export function taskEventsFor(object) {
  return OBJECT_EVENTS[object] || []
}

/**
 * A new task's form: an issue task, daily at 08:00 in the viewer's zone, notify.
 * @param {string} [tz]
 * @returns {TaskForm}
 */
export function emptyTaskForm(tz = '') {
  return {
    task_id: '', name: '', template: '', object: 'issue', where: [], query: '', maxObjects: 100,
    trigger: 'daily', at: '', interval: 60, atTime: '08:00', weekdays: [1], monthDay: 1, cron: '', on: 'issue_new', tz: tz || 'UTC',
    action: 'notify', channel: '', label: '', priority: 3, mention: '', mentionAssignee: false, prompt: '', agent: '',
    state: 'on', tenants: '',
  }
}

/** A `once` task's instant as the form's local yyyy-mm-ddThh:mm in tz (ignoring Go zero time). */
function localAt(iso, tz) {
  const t = Date.parse(String(iso || ''))
  if (Number.isNaN(t) || new Date(t).getUTCFullYear() <= 1) return ''
  const civil = zoneCivil(t, tz)
  return Number.isNaN(civil) ? '' : new Date(civil).toISOString().slice(0, 16)
}

function triggerForm(f, kind, s) {
  f.trigger = kind === 'cron' || TASK_TRIGGERS.includes(kind) ? kind : f.trigger
  if (f.trigger === 'once' && s.at) f.at = localAt(s.at, f.tz)
  if (s.interval_min) f.interval = Number(s.interval_min)
  if (s.at_time) f.atTime = String(s.at_time)
  if (Array.isArray(s.weekdays) && s.weekdays.length) f.weekdays = s.weekdays.map(Number)
  if (kind === 'monthly') f.monthDay = Number(s.month_day || 0)
  if (s.cron) f.cron = String(s.cron)
  if (s.on) f.on = String(s.on)
}

function actionForm(f, kind, s) {
  f.action = TASK_ACTIONS.includes(kind) ? kind : f.action
  f.channel = String(s.channel || '')
  f.label = String(s.label || '')
  if (s.priority) f.priority = Number(s.priority)
  f.mention = Array.isArray(s.mention) ? s.mention.join(', ') : ''
  f.mentionAssignee = s.mention_assignee === true
  f.prompt = String(s.prompt || '')
  f.agent = String(s.agent || '')
}

/**
 * The editor's form for a task as /v1/tasks answers it.
 * @param {Record<string, any> | null | undefined} task
 * @returns {TaskForm}
 */
export function taskForm(task) {
  const t = task && typeof task === 'object' ? task : {}
  const f = emptyTaskForm(String(t.tz || 'UTC'))
  Object.assign(f, {
    task_id: String(t.task_id || ''), name: String(t.name || ''), template: String(t.template || ''),
    object: TASK_OBJECTS.includes(t.scope_object) ? t.scope_object : f.object,
    where: Array.isArray(t.scope_where) ? t.scope_where.map(String) : [], query: String(t.scope_query || ''),
    maxObjects: Number(t.max_objects) || 100, state: t.state === 'paused' ? 'paused' : 'on',
    tenants: Array.isArray(t.tenants) ? t.tenants.join(', ') : '',
  })
  triggerForm(f, String(t.trigger_kind || ''), t.trigger_spec || {})
  actionForm(f, String(t.action_kind || ''), t.action_spec || {})
  return f
}

/** A comma or space list as distinct non-empty strings. */
export function splitList(v) {
  return [...new Set(String(v || '').split(/[\s,]+/).map((x) => x.trim()).filter(Boolean))]
}

function triggerSpec(f) {
  switch (f.trigger) {
    case 'once': return { at: LOCAL_AT.test(f.at) ? new Date(zoneInstant(Date.parse(f.at + ':00Z'), f.tz)).toISOString() : '' }
    case 'every_n_minutes': return { interval_min: Number(f.interval) }
    case 'daily': return { at_time: f.atTime }
    case 'weekly': return { at_time: f.atTime, weekdays: [...new Set(f.weekdays.map(Number))].sort((a, b) => a - b) }
    case 'monthly': return Number(f.monthDay) ? { at_time: f.atTime, month_day: Number(f.monthDay) } : { at_time: f.atTime }
    case 'cron': return { cron: String(f.cron).trim() }
    default: return { on: f.on }
  }
}

function actionSpec(f) {
  switch (f.action) {
    case 'move': return { channel: f.channel.trim().replace(/^#/, '') }
    case 'label': return { label: f.label }
    case 'set_priority': return { priority: Number(f.priority) }
    case 'notify': return { mention: splitList(f.mention), mention_assignee: Boolean(f.mentionAssignee) }
    case 'agent': return f.agent.trim() ? { prompt: f.prompt.trim(), agent: f.agent.trim() } : { prompt: f.prompt.trim() }
    default: return {}
  }
}

/**
 * The POST / PUT body of a form (9.1.5): each spec holds only its kind's fields.
 * `instance` adds the workspaces an instance task runs in (5.1, [] = every one).
 * @param {TaskForm} f
 * @param {{ instance?: boolean }} [opts]
 */
export function taskBody(f, opts = {}) {
  const body = {
    name: f.name.trim(), template: f.template, scope_object: f.object, scope_where: f.object === 'issue' ? [] : f.where.slice(),
    scope_query: f.query.trim(), max_objects: Number(f.maxObjects), trigger_kind: f.trigger, trigger_spec: triggerSpec(f),
    tz: f.tz || 'UTC', action_kind: f.action, action_spec: actionSpec(f), state: f.state,
  }
  if (opts.instance) body.tenants = splitList(f.tenants)
  return body
}

function triggerErrors(f, floor) {
  const out = []
  const clock = ['daily', 'weekly', 'monthly'].includes(f.trigger)
  if (f.trigger === 'once' && !LOCAL_AT.test(f.at)) out.push(['at', 'tasks.err.at'])
  const n = Number(f.interval)
  if (f.trigger === 'every_n_minutes' && !(Number.isInteger(n) && n >= floor && n <= TASK_INTERVAL_MAX)) out.push(['interval', 'tasks.err.interval'])
  if (clock && !CLOCK.test(f.atTime)) out.push(['atTime', 'tasks.err.at_time'])
  if (f.trigger === 'weekly' && !f.weekdays.length) out.push(['weekdays', 'tasks.err.weekdays'])
  const md = Number(f.monthDay)
  if (f.trigger === 'monthly' && !(Number.isInteger(md) && md >= 0 && md <= 28)) out.push(['monthDay', 'tasks.err.month_day'])
  if (f.trigger === 'cron' && !parseCron(f.cron).ok) out.push(['cron', 'tasks.err.cron'])
  if (f.trigger === 'event' && !taskEventsFor(f.object).includes(f.on)) out.push(['on', 'tasks.err.event'])
  return out
}

function actionErrors(f) {
  const out = []
  if (!taskActionsFor(f.object).includes(f.action)) out.push(['action', 'tasks.err.action'])
  if (f.action === 'move' && !f.channel.trim()) out.push(['channel', 'tasks.err.channel'])
  if (f.action === 'label' && !f.label) out.push(['label', 'tasks.err.label'])
  const p = Number(f.priority)
  if (f.action === 'set_priority' && !(Number.isInteger(p) && p >= 1 && p <= 5)) out.push(['priority', 'tasks.err.priority'])
  if (f.action === 'notify' && !splitList(f.mention).length && !f.mentionAssignee) out.push(['mention', 'tasks.err.mention'])
  const len = f.prompt.trim().length
  if (f.action === 'agent' && !(len >= 1 && len <= TASK_PROMPT_MAX)) out.push(['prompt', 'tasks.err.prompt'])
  return out
}

/** A positive key: or epic: leaf (the hub's syntactic D24 test, read here as a hint). */
const BOUND_LEAF = /(^|[\s(])(key|epic):[^\s)]/i

/** D24 and D3: a member's task is bound (its channels, or an issue's key: / epic:) and never a channel task. */
function memberErrors(f) {
  if (f.object === 'channel') return [['object', 'tasks.err.member_channel']]
  if (f.object === 'issue' && !BOUND_LEAF.test(f.query)) return [['query', 'tasks.err.member_unbound_issue']]
  if (f.object !== 'issue' && !f.where.length) return [['where', 'tasks.err.member_unbound_where']]
  return []
}

/**
 * The fields a save needs and lacks, each with its message key, in the
 * editor's order (6.3): what it concerns, when, what it does. [] = savable.
 * The hub re-checks all of it (400 bad_task names the field; a member's
 * unbound task is 403 not_allowed, D24).
 * @param {TaskForm} f
 * @param {{ floor?: number, member?: boolean }} [opts] the instance's tasks.min_interval_min; a viewer who is no admin
 * @returns {[string, string][]}
 */
export function taskFormErrors(f, opts = {}) {
  const floor = Number(opts.floor) || TASK_INTERVAL_FLOOR
  const out = opts.member ? memberErrors(f) : []
  const name = f.name.trim().length
  if (!(name >= 1 && name <= TASK_NAME_MAX)) out.push(['name', 'tasks.err.name'])
  if (!TASK_OBJECTS.includes(f.object)) out.push(['object', 'tasks.err.object'])
  const m = Number(f.maxObjects)
  if (!(Number.isInteger(m) && m >= 1 && m <= TASK_MAX_OBJECTS)) out.push(['maxObjects', 'tasks.err.max_objects'])
  return out.concat(triggerErrors(f, floor), actionErrors(f))
}

const WEEKDAYS = ['', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']

/** @param {TaskForm} f @param {{ now?: number }} opts @returns {TaskSummaryPart} */
function whenPart(f, opts) {
  const tz = f.tz || 'UTC'
  switch (f.trigger) {
    case 'once': return { key: 'tasks.summary.when.once', params: { at: f.at.replace('T', ' '), tz } }
    case 'every_n_minutes': return { key: 'tasks.summary.when.every_n_minutes', params: { n: Number(f.interval) } }
    case 'daily': return { key: 'tasks.summary.when.daily', params: { time: f.atTime, tz } }
    case 'weekly': return { key: 'tasks.summary.when.weekly', params: { time: f.atTime, tz }, days: f.weekdays.map((d) => `tasks.weekday.${WEEKDAYS[d]}`) }
    case 'monthly': return Number(f.monthDay)
      ? { key: 'tasks.summary.when.monthly', params: { day: Number(f.monthDay), time: f.atTime, tz } }
      : { key: 'tasks.summary.when.monthly_last', params: { time: f.atTime, tz } }
    case 'cron': return { key: 'tasks.summary.when.cron', params: { cron: f.cron.trim(), tz }, next: cronNextTimes(f.cron, tz, Number(opts.now) || Date.now()) }
    default: return { key: `tasks.summary.when.event.${f.on}`, params: {} }
  }
}

/** @param {TaskForm} f @returns {TaskSummaryPart} */
function whatPart(f) {
  const q = f.query.trim()
  const where = f.object === 'issue' || !f.where.length ? '' : f.where.map((c) => `#${c}`).join(', ')
  const key = `tasks.summary.what.${f.object}${where ? '_in' : ''}${q ? '_q' : ''}`
  return { key, params: { where, query: q } }
}

/** @param {TaskForm} f @returns {TaskSummaryPart} */
function doesPart(f) {
  switch (f.action) {
    case 'move': return { key: 'tasks.summary.does.move', params: { channel: `#${f.channel.trim().replace(/^#/, '')}` } }
    case 'label': return { key: 'tasks.summary.does.label', params: { label: f.label } }
    case 'set_priority': return { key: 'tasks.summary.does.set_priority', params: { priority: Number(f.priority) } }
    case 'notify': {
      const who = splitList(f.mention).join(', ')
      const key = f.mentionAssignee ? (who ? 'notify_both' : 'notify_assignees') : 'notify'
      return { key: `tasks.summary.does.${key}`, params: { who } }
    }
    case 'agent': return { key: f.agent.trim() ? 'tasks.summary.does.agent_named' : 'tasks.summary.does.agent', params: { agent: f.agent.trim() } }
    default: return { key: 'tasks.summary.does.archive', params: {} }
  }
}

/**
 * The summary sentence's parts (6.3 step 4): when, what, does. The editor
 * renders them with `tasks.summary.sentence`; a weekly `when` carries its
 * day keys, a cron `when` its next three fire times (task-cron.mjs, the
 * hub's rule copied: 4.2.1's "next: <three times>").
 * @param {TaskForm} f
 * @param {{ now?: number }} [opts]
 * @returns {{ when: TaskSummaryPart, what: TaskSummaryPart, does: TaskSummaryPart }}
 */
export function taskSummaryParts(f, opts = {}) {
  return { when: whenPart(f, opts), what: whatPart(f), does: doesPart(f) }
}

/**
 * A template's form (section 7; D22: 7.2 notifies with mention_assignee on).
 * The editor shows it; the person changes anything before saving.
 * @param {string} id one of TASK_TEMPLATES
 * @param {{ tz?: string, channel?: string, name?: string, prompt?: string }} [opts] `name` and an agent
 *   template's `prompt` come translated (tasks.template.<id>.name / .prompt): the words of section 7
 * @returns {TaskForm}
 */
export function taskTemplateForm(id, opts = {}) {
  const f = emptyTaskForm(opts.tz)
  const set = (o) => Object.assign(f, { template: id, name: opts.name || id }, o)
  switch (id) {
    case 'channel_digest': return set({ object: 'message', where: opts.channel ? [opts.channel] : [], query: 'after:1d', trigger: 'daily', atTime: '08:00',
      action: 'agent', prompt: opts.prompt || '' })
    case 'stale_issues': return set({ object: 'issue', query: 'status:wip idle:7d', trigger: 'weekly', weekdays: [1], atTime: '09:00', action: 'notify', mentionAssignee: true })
    case 'idle_topics': return set({ object: 'topic', query: 'idle:30d', trigger: 'daily', atTime: '03:00', action: 'archive' })
    case 'weekly_status': return set({ object: 'issue', query: 'changed:7d', trigger: 'weekly', weekdays: [5], atTime: '15:00',
      action: 'agent', prompt: opts.prompt || '' })
    default: return f
  }
}

/**
 * GET /v1/tasks' filter for a dialog's object: ?channel=, ?topic=, ?issue=, ?epic= (9.1.5).
 * @param {TaskScope | null | undefined} scope
 * @returns {import('./scheduled-tasks').TaskListFilter}
 */
export function taskListFilter(scope) {
  return scope && scope.id ? { [scope.kind]: scope.id } : {}
}

/**
 * The scope a dialog's object binds a new task to (6.2, D24): a channel's
 * `where`; a topic's channel and `topic:<task_id>`; an issue's `key:<KEY>`;
 * an epic's (a level-1 row, epic or feature) `epic:<KEY>`. The binding
 * leads the query, so a person's own conditions follow it.
 * @param {TaskForm} f
 * @param {TaskScope | null | undefined} scope
 * @returns {TaskForm}
 */
export function bindTaskScope(f, scope) {
  if (!scope || !scope.id) return f
  const leaf = taskScopeLeaf(scope)
  if (scope.kind === 'channel') Object.assign(f, { object: f.object === 'issue' ? 'topic' : f.object, where: [scope.id] })
  if (scope.kind === 'topic') Object.assign(f, { object: 'topic', where: scope.channel ? [scope.channel] : [] })
  if (scope.kind === 'issue' || scope.kind === 'epic') Object.assign(f, { object: 'issue', where: [] })
  if (leaf && !f.query.split(/\s+/).includes(leaf)) f.query = `${leaf} ${f.query}`.trim()
  if (f.trigger === 'event' && !taskEventsFor(f.object).includes(f.on)) f.on = taskEventsFor(f.object)[0] || ''
  if (!taskActionsFor(f.object).includes(f.action)) f.action = taskActionsFor(f.object)[0]
  return f
}

/** The query leaf a scope binds (none for a channel: its `where` binds it). @param {TaskScope | null | undefined} scope */
export function taskScopeLeaf(scope) {
  if (!scope || !scope.id) return ''
  return { topic: `topic:${scope.id}`, issue: `key:${scope.id}`, epic: `epic:${scope.id}` }[scope.kind] || ''
}

/** An issue's or an epic's scope (6.2, D23): its own module, the first screen runs it (R7 W1). */
export { issueTaskScope } from './task-scope.mjs'

/**
 * What the viewer may do with a listed task (D3, D17): an admin (a holder
 * of tenant.settings) every write; a member writes only the tasks they own
 * and reads the others. The hub re-checks every write (403 not_allowed).
 * @param {{ owner_id?: string }} task
 * @param {{ humanId?: string | null, admin?: boolean }} me
 */
export function taskMayEdit(task, me) {
  if (me && me.admin) return true
  return Boolean(me && me.humanId && task && task.owner_id === me.humanId)
}

/** The row's state label: on, or paused with its reason (4.4). */
export function taskStateKey(task) {
  if (!task || task.state !== 'paused') return 'tasks.state.on'
  const r = String(task.paused_reason || '')
  return ['done', 'owner_left', 'failing', 'cap', 'channel_moved', 'by_person'].includes(r) ? `tasks.state.paused_${r}` : 'tasks.state.paused'
}

const OUTCOMES = ['running', 'ok', 'partial', 'failed', 'skipped']

/** A run's outcome label key (4.6). */
export function taskOutcomeKey(outcome) {
  return OUTCOMES.includes(outcome) ? `tasks.outcome.${outcome}` : 'tasks.outcome.none'
}

/** The hub's refusal (9.1.5) as a message key; `field` names a bad_task's field. */
export function taskErrorKey(err) {
  const e = err && typeof err === 'object' ? err : {}
  const code = String(e.token || e.error || '')
  if (['bad_task', 'bad_query', 'bad_label', 'not_allowed', 'cap_reached', 'not_found', 'bad_setting'].includes(code)) return `tasks.err.hub_${code}`
  return 'tasks.err.hub_failed'
}

/**
 * The conditions the editor offers as fields (4.1: from, in channel, has a
 * file, kind, status, priority, label, idle for), written as query terms
 * the person may still edit. Empty fields write nothing.
 * @param {{ from?: string, channel?: string, file?: boolean, kind?: string, status?: string, priority?: string | number, label?: string, idle?: string }} c
 */
export function conditionTerms(c) {
  const o = c && typeof c === 'object' ? c : {}
  const v = (s) => String(s || '').trim()
  const quote = (s) => (/\s/.test(s) ? `"${s.replace(/"/g, '')}"` : s)
  const terms = []
  if (v(o.from)) terms.push(`from:${quote(v(o.from))}`)
  if (v(o.channel)) terms.push(`in:#${v(o.channel).replace(/^#/, '')}`)
  if (o.file) terms.push('has:file')
  if (v(o.kind)) terms.push(`is:${v(o.kind)}`)
  if (v(o.status)) terms.push(`status:${v(o.status)}`)
  if (v(o.priority)) terms.push(`priority:${v(o.priority)}`)
  if (v(o.label)) terms.push(`label:${quote(v(o.label))}`)
  if (v(o.idle)) terms.push(`idle:${v(o.idle)}`)
  return terms.join(' ')
}

/**
 * Whether the Instance section shows (6.2, D10): only when the hub answered
 * GET /v1/operator/task-settings with its settings. Its 403 not_allowed to
 * an admin of any other workspace, or a failed read, hides it.
 * @param {unknown} answer the read's body, or null when it failed
 */
export function instanceSectionShown(answer) {
  const a = answer && typeof answer === 'object' ? /** @type {{ settings?: unknown }} */ (answer) : null
  return Boolean(a && a.settings && typeof a.settings === 'object' && !Array.isArray(a.settings))
}

const usageNum = (v) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : 0)
const usageCell = (n, cap) => ({ n: usageNum(n), cap: usageNum(cap), full: usageNum(n) >= usageNum(cap) })

/**
 * The Instance view's usage table (6.2, SPL-7560): GET
 * /v1/operator/task-usage as rows, the instance tasks' own first (D16,
 * tenant ''), then each live workspace in the hub's order. Each count sits
 * next to its cap; `full` is the runner's own test at claim (5.3: n >= cap).
 * null when the answer is not a usage answer, so the view shows its
 * "could not be read" line instead of a blank or made-up numbers.
 * @param {unknown} answer the read's body, or null when it failed
 * @returns {Array<{ tenant: string, instance: boolean, enabled: boolean, tasks: { n: number, cap: number, full: boolean }, runs: { n: number, cap: number, full: boolean }, tokens: { n: number, cap: number, full: boolean } }> | null}
 */
export function taskUsageRows(answer) {
  const a = answer && typeof answer === 'object' ? /** @type {{ instance?: unknown, workspaces?: unknown }} */ (answer) : null
  if (!a || !Array.isArray(a.workspaces)) return null
  const row = (r, instance) => {
    const u = r && typeof r === 'object' ? /** @type {Record<string, unknown>} */ (r) : {}
    return {
      tenant: instance ? '' : String(u.tenant || ''), instance, enabled: u.enabled === true,
      tasks: usageCell(u.tasks, u.max_tasks), runs: usageCell(u.runs_today, u.runs_per_day), tokens: usageCell(u.tokens_month, u.tokens_per_month),
    }
  }
  const out = a.instance && typeof a.instance === 'object' ? [row(a.instance, true)] : []
  for (const w of a.workspaces) if (w && typeof w === 'object' && /** @type {{ tenant?: unknown }} */ (w).tenant) out.push(row(w, false))
  return out
}

/**
 * A topic's or a message's stored labels (4.3.1, SPL-7560): GET
 * /v1/{topics|messages}/{id}/labels -> {"labels": [...]} as the label ids,
 * unique and sorted; [] for none or an answer of another shape.
 * @param {unknown} answer
 * @returns {string[]}
 */
export function objectLabelIds(answer) {
  const a = answer && typeof answer === 'object' ? /** @type {{ labels?: unknown }} */ (answer) : null
  const ids = a && Array.isArray(a.labels) ? a.labels.filter((x) => typeof x === 'string' && x) : []
  return [...new Set(ids)].sort()
}
