/**
 * Issues, the way Linear keeps them (specs/039, contracts/issues-v1.md).
 * Pure helpers the issues store and the Issues pages share: the workflow
 * order, the priority and level scales, grouping, the hub's sort and filters
 * mirrored client side (so a live frame lands in the right place without a
 * refetch), frame application and the deadline <-> datetime-local bridge.
 */

import { ISSUE_CHANNEL } from './parent-section.mjs'
import { isAiMessage } from './typed-by.mjs'
import { ISSUE_FIELDS, pickIssueFields } from './issue-fields.mjs'
export { ISSUE_FIELDS, issueFieldText } from './issue-fields.mjs'
import { MOCK_DEFAULT_TOPIC, MOCK_GONE_TOPIC, mockCreateDiscussions, mockFullDiscussions, mockLinkDiscussion, mockUnlinkDiscussion, normalizeDiscussions } from './issue-discussions.mjs'
/** issues-v1 §8: the tree's kinds. Level 1 = epic | feature. */
export const ISSUE_KINDS = ['epic', 'feature', 'issue', 'subtask']
export const isTopKind = (k) => k === 'epic' || k === 'feature'

/** The owner's statuses in list order (rdb 0054, topic f2c32da2; rdb 0061,
 *  SPL-966): shown as 01-eval, 02-todo, 03-wip, 03-diss, 05-blocked,
 *  06-onhold, 07-qas, 09-done (issues-v1 §2). */
export const ISSUE_STATUSES = ['eval', 'todo', 'wip', 'diss', 'blocked', 'onhold', 'qas', 'done']
/** SPL-7077 (owner HUM-10, t1 327bbab9): per-epic status filter values for archived rows. */
export const ISSUE_STATUS_ARCHIVED = 'archived'
export const ISSUE_STATUS_NON_ARCHIVED = 'non-archived'
/** paused is onhold's alias, never stored (SPL-6895, owner msg 58b65193) */
const aliasStatus = (s) => (s === 'paused' ? 'onhold' : s)
const queryStatus = (s) => (s === '10-archived' ? ISSUE_STATUS_ARCHIVED : aliasStatus(s))
/** a first-set status (before rdb 0054) -> its successor; the alias too */
const LEGACY_STATUS = { backlog: 'eval', in_progress: 'wip', in_review: 'qas', canceled: 'diss' }
export const normalizeStatus = (s) => LEGACY_STATUS[s] || aliasStatus(s)
/** Filter-only normalization: maps 10-archived -> archived, keeps non-archived. */
export const normalizeFilterStatus = (s) => (s === '10-archived' ? ISSUE_STATUS_ARCHIVED : s === ISSUE_STATUS_NON_ARCHIVED ? ISSUE_STATUS_NON_ARCHIVED : normalizeStatus(s))
/** prio (rdb 0054, topic d81cbf47): 1 highest .. 5 lowest, 5 for a new issue */
export const PRIO_DEFAULT = 5

/** One issue as the hub sent it, with every field present and typed. */
export function normalizeIssue(raw) {
  const r = raw || {}
  const labels = Array.isArray(r.labels) ? r.labels.map(String) : []
  /* SPL-18 (rdb 0053): epic | feature (level 1), issue (level 2), subtask
     (level 3); an older hub marked an epic with the `epic` label only */
  const kind = ISSUE_KINDS.includes(r.kind) ? r.kind : labels.includes('epic') ? 'epic' : 'issue'
  const top = kind === 'epic' || kind === 'feature'
  return {
    kind,
    epic: top ? '' : String(r.epic || (kind === 'issue' ? r.parent : '') || ''),
    key: String(r.key || ''),
    number: Number(r.number) || 0,
    title: String(r.title || ''),
    description: String(r.description || ''),
    /* SPL-9355: the 11 fields; a list row carries none */
    ...pickIssueFields(r),
    status: ISSUE_STATUSES.includes(normalizeStatus(r.status)) ? normalizeStatus(r.status) : 'eval',
    priority: Number(r.priority) || PRIO_DEFAULT,
    level: Number(r.level) || 0,
    assignee: String(r.assignee || ''),
    /* SPL-7177 (rdb 0347): who reviews it: the R7 seat, an agent id bare or
       <id>@<box>, or a member HUM-<n> (SPL-9229); '' = none (an older hub sends no field) */
    reviewer: String(r.reviewer || ''),
    labels,
    deadline: String(r.deadline || ''),
    parent: String(r.parent || ''),
    task_id: String(r.task_id || ''),
    channel: String(r.channel || ISSUE_CHANNEL),
    created_by: String(r.created_by || ''),
    created_at: String(r.created_at || ''),
    updated_by: String(r.updated_by || ''),
    updated_at: String(r.updated_at || ''),
    completed_at: String(r.completed_at || ''),
    canceled_at: String(r.canceled_at || ''),
    archived_at: String(r.archived_at || ''),
    /* SPL-1559 (rdb 0184): the viewer has not opened it yet (the hub's
       per-viewer mark on a list or single read; a live frame has none) */
    unopened: r.unopened === true,
    /* SPL-1593 (rdb 0194): the discussions it links, at least one on the hub;
       a list read carries the links, a single read their state and title */
    discussions: normalizeDiscussions(r.discussions),
  }
}

/**
 * SPL-1559: the hub's rule for an issue that can be new to `me` (hub
 * issue_opens.go issueUnopened, less the opened set): still to do, not a
 * level-1 row, assigned to me or mine to review (SPL-9229), and created by
 * someone else.
 */
export function unopenedCandidate(issue, me) {
  const i = issue || {}
  return !!me && !i.archived_at && (i.assignee === me || i.reviewer === me) && i.created_by !== me && !isTopKind(i.kind) && i.status !== 'done' && i.status !== 'diss'
}

export function normalizeLabel(raw) {
  const r = raw || {}
  return { id: String(r.id || ''), name: String(r.name || r.id || ''), color: String(r.color || '#6b7280') }
}

const prioRank = (p) => Number(p) || PRIO_DEFAULT
const ms = (s) => {
  const t = Date.parse(String(s || ''))
  return Number.isFinite(t) ? t : NaN
}

/**
 * SPL-8992 (owner msg fa4319c9): archived rows after every live one, whatever
 * the sort column and direction; the first key of every Issues list order.
 */
export const cmpArchivedLast = (x, y) => (x.archived_at ? 1 : 0) - (y.archived_at ? 1 : 0)

/**
 * The hub's order (hub.SortIssues): archived last (SPL-8992); priority urgent first and none last;
 * level top of the tree first (1 epic / feature, 2 issue, 3 subtask); deadline soonest first and none last; updated /
 * created newest first. Ties: the newest number first. Returns a new array.
 */
export function sortIssues(list, by = 'priority') {
  const out = (list || []).slice()
  out.sort((x, y) => {
    let c = cmpArchivedLast(x, y)
    if (c) return c
    switch (by || 'priority') {
      case 'priority':
        c = prioRank(x.priority) - prioRank(y.priority)
        break
      case 'level':
        c = (Number(x.level) || 0) - (Number(y.level) || 0)
        break
      case 'deadline': {
        const a = ms(x.deadline)
        const b = ms(y.deadline)
        if (Number.isNaN(a) && !Number.isNaN(b)) c = 1
        else if (!Number.isNaN(a) && Number.isNaN(b)) c = -1
        else if (!Number.isNaN(a)) c = a - b
        break
      }
      case 'updated':
        c = (ms(y.updated_at) || 0) - (ms(x.updated_at) || 0)
        break
      case 'created':
        c = (ms(y.created_at) || 0) - (ms(x.created_at) || 0)
        break
    }
    return c !== 0 ? c : (Number(y.number) || 0) - (Number(x.number) || 0)
  })
  return out
}

/** The direction a hub sort runs without ?dir= (hub issueSortDir). */
const HUB_SORT_DIR = { priority: 'asc', level: 'asc', deadline: 'asc', updated: 'desc', created: 'desc', number: 'desc',
  title: 'asc', status: 'asc', assignee: 'asc', label: 'asc', default: 'asc' }

/* one row's value in a hub sort column; '' is empty and sorts last either way */
function hubCell(i, by) {
  switch (by) {
    case 'priority': case 'default': return Number(i.priority) || ''
    case 'level': return Number(i.level) || ''
    case 'deadline': return Number.isNaN(ms(i.deadline)) ? '' : ms(i.deadline)
    case 'updated': return ms(i.updated_at) || 0
    case 'created': return ms(i.created_at) || 0
    case 'number': return Number(i.number) || 0
    case 'title': return { s: String(i.title || '').toLowerCase() }
    case 'status': return i.archived_at ? ISSUE_STATUSES.length : ISSUE_STATUSES.indexOf(i.status)
    case 'assignee': return i.assignee ? { s: i.assignee } : ''
    case 'label': return (i.labels || []).length ? { s: (i.labels || []).slice().sort()[0] } : ''
  }
  return 0
}

/**
 * The hub's paged order (hub issueLess, issues_page.go): archived last
 * (SPL-8992), then the column in its
 * direction, empty last; "default" then updated newest first; then the
 * newest number. Returns a new array.
 */
export function orderIssues(list, by = 'priority', dir = '') {
  const sign = (dir || HUB_SORT_DIR[by] || 'asc') === 'desc' ? -1 : 1
  const cmp = (a, b) => {
    if (a === '' || b === '') return a === b ? 0 : a === '' ? 1 : -1
    if (typeof a === 'object') return (a.s < b.s ? -1 : a.s > b.s ? 1 : 0) * sign
    return (a - b) * sign
  }
  return (list || []).slice().sort((x, y) => {
    const c = cmpArchivedLast(x, y) || cmp(hubCell(x, by), hubCell(y, by))
    if (c) return c
    if (by === 'default') {
      const u = (ms(y.updated_at) || 0) - (ms(x.updated_at) || 0)
      if (u) return u
    }
    return (Number(y.number) || 0) - (Number(x.number) || 0)
  })
}

function matchStatus(issue, f) {
  const hasStatus = Array.isArray(f.status) && f.status.length > 0
  const want = hasStatus ? f.status.map(normalizeFilterStatus) : []
  if (issue.archived_at) return hasStatus ? want.includes(ISSUE_STATUS_ARCHIVED) : Boolean(f.includeArchived)
  if (!hasStatus) return true
  return want.includes(ISSUE_STATUS_NON_ARCHIVED) || want.includes(issue.status)
}

/**
 * Filters on every attribute (issues-v1 §4). Each set is any-of; an empty
 * set matches everything. assignee accepts 'me' (with `me`) and 'none';
 * reviewer accepts 'none'; mine keeps the issues `me` is assigned or reviews.
 * deadlineBefore / deadlineAfter are ISO strings; an issue with no deadline
 * never matches either.
 * @param {ReturnType<typeof normalizeIssue>} issue
 * kind is 'epic' | 'issue'; epic keeps the issues of those epics.
  * @param {{ kind?: string, epic?: string[], status?: string[], priority?: number[], level?: number[], assignee?: string[], reviewer?: string[], mine?: boolean, label?: string[], deadlineBefore?: string, deadlineAfter?: string, includeArchived?: boolean }} f
 * @param {string} [me]
 */
export function matchIssue(issue, f = {}, me = '') {
  const has = (a) => Array.isArray(a) && a.length > 0
  if (f.kind && !String(f.kind).split(',').includes(issue.kind)) return false
  if (has(f.parent) && !f.parent.map((e) => String(e).toUpperCase()).includes(issue.parent.toUpperCase())) return false
  if (has(f.epic) && (issue.kind === 'epic' || !f.epic.map((e) => String(e).toUpperCase()).includes(issue.epic.toUpperCase()))) return false
  if (!matchStatus(issue, f)) return false
  if (has(f.priority) && !f.priority.map(Number).includes(Number(issue.priority))) return false
  if (has(f.level) && !f.level.map(Number).includes(Number(issue.level))) return false
  if (has(f.assignee)) {
    const want = f.assignee.map((a) => (a === 'me' ? me : a === 'none' ? '' : a))
    if (!want.includes(issue.assignee)) return false
  }
  if (has(f.reviewer) && !f.reviewer.map((a) => (a === 'none' ? '' : a)).includes(issue.reviewer || '')) return false
  if (f.mine && !(me && (issue.assignee === me || issue.reviewer === me))) return false
  if (has(f.label) && !issue.labels.some((l) => f.label.includes(l))) return false
  /* spec 153 B5a: ?discussion=<topic uuid> keeps the issues linked to that topic */
  if (f.discussion && !(issue.discussions || []).some((d) => d && d.task_id === f.discussion)) return false
  const d = ms(issue.deadline)
  if (f.deadlineBefore && (Number.isNaN(d) || !(d < ms(f.deadlineBefore)))) return false
  if (f.deadlineAfter && (Number.isNaN(d) || d < ms(f.deadlineAfter))) return false
  return true
}

/**
 * The URL query the hub reads (issues-v1 §4) for a filter + sort, and a
 * page (t1 d5d00918): `dir`, `limit` and the `cursor` of the page before.
 */
export function issueQuery(filter = {}, sort = '', page = {}) {
  const q = new URLSearchParams()
  if (filter.kind) q.set('kind', filter.kind)
  for (const k of ['epic', 'parent', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label']) {
    const v = filter[k]
    if (Array.isArray(v) && v.length) q.set(k, (k === 'status' ? v.map(queryStatus) : v).join(','))
  }
  if (filter.mine) q.set('mine', '1')
  if (filter.includeArchived) q.set('include_archived', '1')
  if (filter.discussion) q.set('discussion', filter.discussion)
  if (filter.deadlineBefore) q.set('deadline_before', filter.deadlineBefore)
  if (filter.deadlineAfter) q.set('deadline_after', filter.deadlineAfter)
  if (sort && sort !== 'priority') q.set('sort', sort)
  if (page.dir) q.set('dir', page.dir)
  if (page.limit) q.set('limit', String(page.limit))
  if (page.cursor) q.set('cursor', page.cursor)
  return q.toString()
}

function mockErr(status, token) {
  return Object.assign(new Error(`spool ${status} ${token}`), { status, token })
}

/* The mock hub's steps (createMockIssues below). Each one takes the tab's
   current `issues` (and `labels`, `now`) so the factory stays a thin shell. */

/** The issue a ref names (`SPL-7` or `7`), or undefined. */
function mockFind(issues, ref) {
  const n = Number(String(ref || '').replace(/^[A-Za-z][A-Za-z0-9]*-/, ''))
  return issues.find((i) => i.number === n)
}

/* SPL-1226: the keys of every descendant of key (its children, then theirs). */
function mockSubtree(issues, key) {
  const out = []
  const queue = [key]
  while (queue.length) {
    const p = queue.shift()
    for (const c of issues) {
      if (c.parent === p) { out.push(c.key); queue.push(c.key) }
    }
  }
  return out
}

/** Issue i with patch b applied by `by`, stamped by `now`. */
function mockApplyPatch(i, b, by, now) {
  const out = { ...i }
  for (const k of ['title', 'description', 'status', 'priority', 'assignee', 'reviewer', 'labels', 'deadline', ...ISSUE_FIELDS]) {
    if (b[k] !== undefined && b[k] !== null) out[k] = k === 'labels' ? b[k].slice() : b[k]
  }
  if (b.epic !== undefined || b.parent !== undefined) out.parent = String(b.epic ?? b.parent ?? '')
  if (b.kind === 'epic' || b.kind === 'feature' || b.kind === 'issue') {
    out.kind = b.kind
    if (isTopKind(b.kind)) out.parent = ''
  }
  out.status = normalizeStatus(out.status)
  if (out.status !== i.status) {
    out.completed_at = out.status === 'done' ? now() : ''
    out.canceled_at = out.status === 'diss' ? now() : ''
  }
  out.updated_by = by
  out.updated_at = now()
  return out
}

/** The hub's checks on a row about to be stored; throws its error. */
function mockCheck(issues, labels, i) {
  if (!String(i.title || '').trim()) throw mockErr(400, 'bad_issue')
  if (!ISSUE_STATUSES.includes(i.status)) throw mockErr(400, 'bad_issue')
  if (!(i.priority >= 1 && i.priority <= 5)) throw mockErr(400, 'bad_issue')
  if (i.labels.some((l) => !labels.some((x) => x.id === l))) throw mockErr(400, 'unknown_label')
  const kids = issues.some((x) => x.parent && x.parent === i.key)
  if (isTopKind(i.kind)) {
    if (i.parent) throw mockErr(400, 'bad_epic')
    return
  }
  const was = mockFind(issues, i.key)
  if (was && isTopKind(was.kind) && kids) throw mockErr(409, 'epic_has_issues')
  if (!i.parent) return /* W16: a lone level-2 issue */
  const parent = mockFind(issues, i.parent)
  if (!parent) throw mockErr(400, 'unknown_parent')
  if (isTopKind(parent.kind)) return
  /* a subtask: its parent is level 2, under a level-1 row or under none */
  const grand = parent.parent ? mockFind(issues, parent.parent) : null
  if ((parent.parent && (!grand || !isTopKind(grand.kind))) || kids) throw mockErr(400, 'bad_epic')
}

/* hub checkEpicField: `epic` names a level-1 row; `parent` also takes a level-2 issue */
function mockEpicField(issues, b) {
  if (!b || !b.epic) return
  const e = mockFind(issues, b.epic)
  if (e && !isTopKind(e.kind)) throw mockErr(400, 'bad_epic')
}

/* the stored row -> what the hub answers: kind subtask, the level-1 key and
   the tree's level (rdb 0056: 1 epic / feature, 2 issue, 3 subtask) */
function mockView(issues, i) {
  if (isTopKind(i.kind)) return { ...i, epic: '', level: 1 }
  const p = mockFind(issues, i.parent)
  if (p && !isTopKind(p.kind)) return { ...i, kind: 'subtask', epic: p.parent || '', level: 3 }
  return { ...i, kind: 'issue', epic: i.parent, level: 2 }
}

/* hub setLevel: a level in the body is only checked against the tree's */
function mockLevelField(issues, b, i, create) {
  const lv = b ? b.level : undefined
  if (lv === undefined || lv === null || (create && lv === 0)) return
  if (!(lv >= 1 && lv <= 3) || lv !== mockView(issues, i).level) throw mockErr(400, 'bad_issue')
}

/** Each level-1 row with the status counts of its level-2 issues. */
function mockSummaries(issues) {
  return issues.filter((e) => isTopKind(e.kind)).map((e) => {
    const mine = issues.filter((i) => !isTopKind(i.kind) && i.parent === e.key)
    const counts = Object.fromEntries(ISSUE_STATUSES.map((st) => [st, mine.filter((i) => i.status === st).length]))
    return { key: e.key, kind: e.kind, number: e.number, title: e.title, status: e.status, total: mine.length, done: counts.done, canceled: counts.diss, counts }
  })
}

/** The filter matchIssue reads, from the hub's list query (issueQuery's inverse). */
function mockFilterOf(q) {
  const csv = (k) => (q.get(k) ? q.get(k).split(',') : [])
  const inc = q.get('include_archived')
  return { kind: q.get('kind') || '', epic: csv('epic'), parent: csv('parent'), status: csv('status'), priority: csv('priority').map(Number), level: csv('level').map(Number),
    assignee: csv('assignee'), reviewer: csv('reviewer'), mine: q.get('mine') === '1', label: csv('label'), deadlineBefore: q.get('deadline_before') || '', deadlineAfter: q.get('deadline_after') || '', discussion: q.get('discussion') || '',
    includeArchived: inc === '1' || inc === 'true' || inc === 'yes' }
}

/* The mock hub's page (hub issues_page.go): the hub's order, the rows after
   the cursor (here the last row's key), `limit` of them. No limit = all. */
function mockPage(matched, q) {
  const ordered = orderIssues(matched, q.get('sort') || 'priority', q.get('dir') || '')
  const at = q.get('cursor') ? ordered.findIndex((i) => i.key === q.get('cursor')) + 1 : 0
  const limit = Number(q.get('limit')) || 0
  const rows = limit ? ordered.slice(at, at + limit) : ordered.slice(at)
  return { rows, next: limit && at + limit < ordered.length ? rows[rows.length - 1].key : '' }
}

/** A new row numbered n from a create body, before the hub's checks. */
function mockNewIssue(body, n, me, at) {
  const lbl = Array.isArray(body.labels) ? body.labels : []
  const kind = isTopKind(body.kind) ? body.kind : lbl.includes('epic') ? 'epic' : 'issue'
  return normalizeIssue({ status: 'eval', ...body, kind, labels: lbl, parent: isTopKind(kind) ? '' : (body.epic || body.parent || ''), key: `SPL-${n}`, number: n,
    task_id: `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`, channel: ISSUE_CHANNEL,
    created_by: me, created_at: at, updated_by: me, updated_at: at })
}

/** localStorage key: how many issues the mock tenant starts with beyond SPL-1. */
/* rdb 0181: the fields an issue's History tab names, in the hub trigger's order */
const HISTORY_FIELDS = ['title', 'description', 'status', 'priority', 'level', 'assignee', 'reviewer', 'kind', 'parent', 'deadline', 'labels', ...ISSUE_FIELDS]

/** The mock twin of the rdb 0181 trigger: one `changed` event per field that moved. */
function mockChanges(was, now) {
  const out = []
  for (const f of HISTORY_FIELDS) {
    const o = Array.isArray(was[f]) ? was[f].join(',') : String(was[f] ?? '')
    const n = Array.isArray(now[f]) ? now[f].join(',') : String(now[f] ?? '')
    if (o === n) continue
    const desc = f === 'description' || ISSUE_FIELDS.includes(f) /* that it changed, not the text (rdb 0438) */
    out.push({ at: now.updated_at, actor: now.updated_by, event: 'changed', field: f, old: desc || o === '' ? null : o, new: desc || n === '' ? null : n })
  }
  return out
}

/** The mock's per-issue history log (rdb 0181), seeded with each issue's created event. */
function mockHistoryLog(issues) {
  const created = (i) => ({ at: i.created_at, actor: i.created_by, event: 'created', old: null, new: null })
  const events = new Map(issues.map((i) => [i.key, [created(i)]]))
  const record = (key, evs) => events.set(key, [...(events.get(key) || []), ...evs])
  return {
    created: (i) => record(i.key, [created(i)]),
    changed: (was, now) => record(now.key, mockChanges(was, now)),
    read: (key) => (events.get(key) || []).map((e) => ({ ...e })),
  }
}

/** issues-v1 history (rdb 0181) of a live issue; 404 for none. */
function mockHistoryOf(i, log) {
  if (!i) throw mockErr(404, 'not_found')
  return { key: i.key, events: log.read(i.key) }
}

export const MOCK_ISSUES_SEED_KEY = 'spool.mock.issues-seed'
/** localStorage key (SPL-1559): how many issues a teammate assigned to me the mock tenant starts with, none opened. */
export const MOCK_ISSUES_NEW_KEY = 'spool.mock.issues-new'
/** localStorage key (SPL-4800): how many subtasks a teammate assigned to me, none opened, under the first new issue (or a new one). */
const MOCK_ISSUES_NEW_SUB_KEY = 'spool.mock.issues-new-sub'
/** the teammate the mock's new issues come from */
const MOCK_TEAMMATE = 'HUM-2'
/** localStorage key (SPL-2120): how many issues an AI agent filed the mock tenant starts with. */
export const MOCK_ISSUES_AGENT_KEY = 'spool.mock.issues-agent'
/** localStorage key (SPL-4648): non-empty = the mock tenant starts with SPL-2 matching every list filter, SPL-3..8 each missing one. */
export const MOCK_ISSUES_SHAPED_KEY = 'spool.mock.issues-shaped'
/** the rows a list-URL test tells apart: one field of the match changed per row */
const MOCK_SHAPED_MATCH = { status: 'wip', priority: 2, assignee: 'HUM-1', labels: ['bug'], deadline: '2026-12-01T10:00:00Z', epic: 'SPL-1' }
const MOCK_SHAPED_OFF = [{}, { status: 'todo' }, { priority: 3 }, { assignee: MOCK_TEAMMATE }, { labels: [] }, { deadline: '2027-06-01T10:00:00Z' }, { epic: '' }]
/** localStorage key (spec 170 B2): a JSON list of tasks with deadlines the mock tenant starts with, for the Calendar's To-do view. */
const MOCK_ISSUES_DUE_KEY = 'spool.mock.issues-due'
/** localStorage key (SPL-7177): a JSON map issue key -> reviewer the mock tenant starts with, e.g. {"SPL-2":"a-336@box-z"}. */
const MOCK_ISSUES_REVIEWER_KEY = 'spool.mock.issues-reviewer'
/** localStorage key (SPL-9660): a JSON list of issue keys the mock tenant starts with archived. */
const MOCK_ISSUES_ARCHIVED_KEY = 'spool.mock.issues-archived'
/** the agent the mock's agent-filed issues come from */
const MOCK_AGENT = 'c-007'

/**
 * SPL-2120 (owner HUM-10, t1 28559e83): an issue an AI agent filed carries
 * the agent bar in the list. The same rule as a message's (HUM-24), read
 * on the issue's creator.
 * @param {{ created_by?: string } | null | undefined} issue
 * @returns {boolean}
 */
export function issueByAgent(issue) {
  return isAiMessage({ from: issue ? issue.created_by : '' })
}

/** statuses whose deadline no longer counts: the work ended (SPL-8739) */
const OVERDUE_ENDED = new Set(['done', 'diss'])

/**
 * SPL-8739 (owner HUM-10, t1 a9b43eff msg 5fa61b0c): an issue that has
 * passed its deadline at `nowMs` and is still open: not done, not diss,
 * not archived. No deadline, or one that does not parse, is never overdue.
 * @param {{ deadline?: string, status?: string, archived_at?: string | null } | null | undefined} issue
 * @param {number} [nowMs]
 * @returns {boolean}
 */
export function issueOverdue(issue, nowMs = Date.now()) {
  if (!issue || issue.archived_at || OVERDUE_ENDED.has(String(issue.status || ''))) return false
  const at = Date.parse(issue.deadline || '')
  return !Number.isNaN(at) && at < nowMs
}

/** a localStorage JSON list of strings; [] without storage */
function mockStoredList(key) {
  try {
    const v = JSON.parse(globalThis.localStorage?.getItem(key) || '[]')
    return Array.isArray(v) ? v.map(String) : []
  } catch { return [] }
}

/** a localStorage count, 0..max; 0 without storage */
function mockStoredCount(key, max) {
  try { return Math.min(max, Number(globalThis.localStorage?.getItem(key)) || 0) } catch { return 0 }
}

/* spec 170 B2: `spool.mock.issues-due` = [{ title, deadline, status?, kind?,
   priority?, mine? }, ...] (at most 50) plays tasks due on given days; mine
   assigns the row to me, else to the teammate */
function mockDueIssues(issues, me, now) {
  let rows = []
  try { rows = JSON.parse(globalThis.localStorage?.getItem(MOCK_ISSUES_DUE_KEY) || '[]') } catch { rows = [] }
  for (const r of Array.isArray(rows) ? rows.slice(0, 50) : []) {
    if (!r || typeof r !== 'object') continue
    const { mine, ...body } = r
    issues.push(mockNewIssue({ status: 'todo', priority: 3, ...body, assignee: mine ? me : MOCK_TEAMMATE, discussions: [{ task_id: MOCK_DEFAULT_TOPIC }] }, issues.length + 1, MOCK_TEAMMATE, now()))
  }
}

/** The mock tenant's first issues, numbered from 1 with no gap. */
function mockSeedIssues(me, now) {
  const issues = [normalizeIssue({ key: 'SPL-1', number: 1, title: 'random', kind: 'epic', labels: ['epic'], status: 'in_progress',
    task_id: '00000000-0000-4000-8000-000000000001', created_by: me, updated_by: me, created_at: now(), updated_at: now(),
    /* SPL-1593: a live topic of the mock feed and one that was deleted */
    discussions: [{ task_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', linked_by: me }, { task_id: MOCK_GONE_TOPIC, linked_by: me }] })]
  /* t1 d5d00918: localStorage `spool.mock.issues-seed` = N plays a tenant
     with N more issues (SPL-2 ..), so a test reaches a second page */
  const seed = mockStoredCount(MOCK_ISSUES_SEED_KEY, 500)
  for (let k = 1; k <= seed; k++) {
    issues.push(mockNewIssue({ title: `mock issue ${k}`, description: `mock issue ${k} text`, priority: 1 + (k % 5), discussions: [{ task_id: MOCK_DEFAULT_TOPIC }] }, issues.length + 1, me, now()))
  }
  /* SPL-1559: `spool.mock.issues-new` = N issues a teammate assigned to me, none opened */
  const fresh = mockStoredCount(MOCK_ISSUES_NEW_KEY, 50)
  for (let k = 1; k <= fresh; k++) {
    issues.push(mockNewIssue({ title: `new for me ${k}`, assignee: me, status: 'todo', discussions: [{ task_id: MOCK_DEFAULT_TOPIC }] }, issues.length + 1, MOCK_TEAMMATE, now()))
  }
  /* SPL-4800: `spool.mock.issues-new-sub` = N subtasks a teammate assigned to me,
     none opened, under the first new-for-me issue (level 3, kind subtask) */
  const subs = mockStoredCount(MOCK_ISSUES_NEW_SUB_KEY, 50)
  const parent = issues.find((i) => i.title === 'new for me 1')
  for (let k = 1; parent && k <= subs; k++) {
    issues.push(mockNewIssue({ title: `new subtask for me ${k}`, assignee: me, status: 'todo', parent: parent.key, discussions: [{ task_id: MOCK_DEFAULT_TOPIC }] }, issues.length + 1, MOCK_TEAMMATE, now()))
  }
  /* SPL-2120: `spool.mock.issues-agent` = N issues an agent filed */
  const byAgent = mockStoredCount(MOCK_ISSUES_AGENT_KEY, 50)
  for (let k = 1; k <= byAgent; k++) {
    issues.push(mockNewIssue({ title: `filed by an agent ${k}`, discussions: [{ task_id: MOCK_DEFAULT_TOPIC }] }, issues.length + 1, MOCK_AGENT, now()))
  }
  if (mockStoredCount(MOCK_ISSUES_SHAPED_KEY, 1)) {
    for (const off of MOCK_SHAPED_OFF) {
      issues.push(mockNewIssue({ ...MOCK_SHAPED_MATCH, title: `shaped ${issues.length + 1}`, discussions: [{ task_id: MOCK_DEFAULT_TOPIC }], ...off }, issues.length + 1, me, now()))
    }
  }
  mockDueIssues(issues, me, now)
  mockReviewers(issues)
  return issues
}

/* SPL-7177: `spool.mock.issues-reviewer` = { key: reviewer } on the seeded rows */
function mockReviewers(issues) {
  let map = {}
  try { map = JSON.parse(globalThis.localStorage?.getItem(MOCK_ISSUES_REVIEWER_KEY) || '{}') || {} } catch { map = {} }
  for (const i of issues) {
    if (typeof map[i.key] === 'string') i.reviewer = map[i.key]
  }
}

/* SPL-1027 / SPL-1226: the hub's soft delete (remove) and archive - for the
   mock (no archived store) both hide the row. Without cascade a parent with
   a live child is refused; with it the whole epic / feature and its
   descendants go, and the answer names them. */
function mockDrop(issues, i, cascade, view) {
  if (!i) throw mockErr(404, 'not_found')
  const kids = mockSubtree(issues, i.key)
  if (!cascade && kids.length) throw mockErr(409, 'issue_has_children')
  const gone = cascade ? new Set([i.key, ...kids]) : new Set([i.key])
  return { issues: issues.filter((x) => !gone.has(x.key)), answer: { issue: view(i), descendants: cascade ? kids : [] } }
}

/** a new label from the mock's label call, or the hub's refusal */
function mockNewLabel(labels, { name = '', color = '' } = {}) {
  const id = String(name).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40)
  if (!id) throw mockErr(400, 'bad_issue')
  if (labels.some((l) => l.id === id)) throw mockErr(409, 'label_exists')
  return normalizeLabel({ id, name: String(name).trim(), color: color || '#6b7280' })
}

/* SPL-1643, the hub's epic close: null when the update closes no epic; a
   close of an epic with open issues is refused without the confirmation. */
function mockEpicClose(issues, was, next, confirmed) {
  const closed = (s) => s === 'done' || s === 'diss'
  if (!isTopKind(next.kind) || next.status === was.status || !closed(next.status)) return null
  const kids = mockSubtree(issues, was.key)
  const open = issues.filter((x) => kids.includes(x.key) && !closed(x.status)).map((x) => x.key)
  if (open.length && !confirmed) {
    throw Object.assign(mockErr(409, 'epic_close_confirm'), {
      detail: `${was.key} has ${open.length} open issues: closing it closes and archives them; send cascade: true to confirm`,
    })
  }
  return { kids, open }
}

/* The mock hub's PATCH: the tab's next `issues` and the answer. */
function mockUpdate({ issues, labels, log, me, now }, ref, body) {
  const { cascade, ...patch } = body
  mockEpicField(issues, patch)
  const i = mockFind(issues, ref)
  if (!i) throw mockErr(404, 'not_found')
  const next = normalizeIssue(mockApplyPatch(i, patch, me, now))
  mockCheck(issues, labels, next)
  mockLevelField(issues, patch, next, false)
  const closing = mockEpicClose(issues, i, next, cascade === true)
  let rows = issues.map((x) => (x.key === i.key ? next : x))
  log.changed(i, next)
  const issue = mockView(rows, next)
  if (!closing) return { issues: rows, answer: { issue } }
  /* SPL-1643: its open issues take its status; all of them are archived */
  const gone = new Set([i.key, ...closing.kids])
  const at = now()
  const archivedRows = rows.filter((x) => gone.has(x.key)).map((x) => {
    const u = closing.open.includes(x.key) ? { ...x, status: next.status, updated_by: me, updated_at: at } : x
    return { ...u, archived_at: at }
  })
  rows = rows.filter((x) => !gone.has(x.key))
  return { issues: rows, archived: archivedRows, answer: { issue, archived: true, closed: closing.open, descendants: closing.kids } }
}

/* SPL-2783: the mock's archive keeps each archived row (with what it took
   along), so unarchive (the phone's Archived · Undo) can bring it back. */
function mockArchiveStore({ rows, set, drop, view, now }) {
  const archived = new Map()
  function archive(ref, cascade) {
    const before = rows()
    const answer = drop(ref, cascade)
    const at = now()
    const gone = new Set([answer.issue.key, ...(answer.descendants || [])])
    archived.set(answer.issue.key, before.filter((x) => gone.has(x.key)).map((x) => ({ ...x, archived_at: at })))
    return { ...answer, issue: { ...answer.issue, archived_at: at } }
  }
  function record(key, items) {
    if (items && items.length) archived.set(key, items)
  }
  function listArchived() {
    const out = []
    for (const items of archived.values()) out.push(...items)
    return out
  }
  function findArchived(ref) {
    return mockFind(listArchived(), ref)
  }
  function unarchive(ref) {
    const key = [...archived.keys()].find((k) => k.toLowerCase() === String(ref || '').toLowerCase())
    if (!key) throw mockErr(404, 'not_found')
    const back = archived.get(key).map((x) => ({ ...x, archived_at: '' }))
    archived.delete(key)
    set([...rows(), ...back])
    return { issue: view(back.find((x) => x.key === key)), descendants: back.map((x) => x.key).filter((k) => k !== key) }
  }
  /* SPL-9660: `spool.mock.issues-archived` = ["SPL-n", ...] starts those issues archived */
  for (const key of mockStoredList(MOCK_ISSUES_ARCHIVED_KEY)) if (mockFind(rows(), key)) archive(key, false)
  return { archive, record, listArchived, findArchived, unarchive }
}

/* The mock hub's GET /v1/view/issues answer, including archived rows when asked (SPL-7077). */
function mockListAnswer(ctx, query) {
  const q = new URLSearchParams(query)
  const f = mockFilterOf(q)
  const wantArch = f.includeArchived || f.status.map(normalizeFilterStatus).includes(ISSUE_STATUS_ARCHIVED)
  const pool = wantArch ? [...ctx.issues, ...ctx.archived()] : ctx.issues
  const matched = pool.map((i) => mockView(pool, i)).map(ctx.mine).filter((i) => matchIssue(i, f, ctx.me))
  const counts = Object.fromEntries(ISSUE_STATUSES.map((st) => [st, matched.filter((i) => !i.archived_at && i.status === st).length]))
  if (wantArch) counts[ISSUE_STATUS_ARCHIVED] = matched.filter((i) => Boolean(i.archived_at)).length
  const { rows, next } = mockPage(matched, q)
  /* P5-06: like the hub's sheet read, a listed row carries no description and none of the 11 fields; the open issue is get(ref) */
  return { prefix: 'SPL', statuses: ISSUE_STATUSES.slice(), counts, issues: rows.map((i) => ({ ...i, description: '', ...pickIssueFields() })), labels: ctx.labels.slice(), channel: ISSUE_CHANNEL, epics: mockSummaries(ctx.issues),
    total: matched.length, next_cursor: next, default_discussion: MOCK_DEFAULT_TOPIC, last_number: ctx.last }
}

/** SPL-9232: an issue another tab wrote, replacing ours by key (its discussions kept) or appended. */
function mockAdopt(issues, i) {
  if (!issues.some((x) => x.key === i.key)) return [...issues, i]
  return issues.map((x) => (x.key === i.key ? { ...x, ...i, discussions: x.discussions } : x))
}

/**
 * The mock hub's issues (mock mode, no hub): the same answers as issues-v1,
 * held in memory for the tab. `now` is injectable for tests.
 */
export function createMockIssues({ me = 'HUM-1', now = () => new Date().toISOString() } = {}) {
  /* the tab starts with the "random" epic rdb 0049 gave every tenant, SPL-1;
     since W16 (spec 047) an issue may also stand alone at level 2 */
  let issues = mockSeedIssues(me, now)
  let last = issues.length
  let labels = [normalizeLabel({ id: 'bug', name: 'Bug', color: '#ef4444' }), normalizeLabel({ id: 'epic', name: 'epic', color: '#8b5cf6' })]
  const opened = new Set() /* SPL-1559 (rdb 0184): the keys this viewer opened */
  const mine = (i) => ({ ...i, unopened: unopenedCandidate(i, me) && !opened.has(i.key) })
  const find = (ref) => mockFind(issues, ref)
  const view = (i) => mockView(issues, i)
  const log = mockHistoryLog(issues) /* rdb 0181; a gone issue's history reads 404 */
  const full = (i) => ({ ...i, discussions: mockFullDiscussions(i.discussions) }) /* SPL-1593: a single read's links */
  const relink = (ref, change) => {
    const i = find(ref)
    if (!i) throw mockErr(404, 'not_found')
    const next = change(i)
    issues = issues.map((x) => (x.key === i.key ? next : x))
    return { issue: full(view(next)) }
  }
  const drop = (ref, cascade) => { const r = mockDrop(issues, find(ref), cascade, view); issues = r.issues; return r.answer }
  const archStore = mockArchiveStore({ rows: () => issues, set: (rows) => { issues = rows }, drop, view, now })
  const findAny = (ref, inc) => find(ref) || (inc ? archStore.findArchived(ref) : undefined)
  return {
    list(query = '') { return mockListAnswer({ issues, archived: archStore.listArchived, mine, me, labels, last }, query) },
    all(withArchived = false) { return withArchived ? [...issues, ...archStore.listArchived()] : issues.slice() }, /* SPL-9232: the #issues topics; adopt = another tab's write; SPL-9660: true adds the archived (store.IssueTopic) */
    adopt(row) {
      const i = normalizeIssue(row)
      if (!i.key) return
      issues = mockAdopt(issues, i)
      last = Math.max(last, i.number)
    },
    get(ref, { includeArchived = false } = {}) {
      const i = findAny(ref, includeArchived)
      if (!i) throw mockErr(404, 'not_found')
      const pool = includeArchived ? [...issues, ...archStore.listArchived()] : issues
      return { issue: full(mine(mockView(pool, i))) }
    },
    /* SPL-1593: POST /v1/issues/{ref}/discussions, DELETE .../discussions/{task} */
    link(ref, discussion) { return relink(ref, (i) => mockLinkDiscussion(i, discussion, me, now())) },
    unlink(ref, task) { return relink(ref, (i) => mockUnlinkDiscussion(i, task)) },
    /* SPL-1559: POST /v1/issues/{ref}/opened */
    opened(ref) {
      const i = find(ref)
      if (!i) throw mockErr(404, 'not_found')
      opened.add(i.key)
      return { key: i.key, unopened: false }
    },
    create(body = {}) {
      mockEpicField(issues, body)
      const discussions = mockCreateDiscussions(body, me, now())
      const i = mockNewIssue({ ...body, discussions }, last + 1, me, now())
      mockCheck(issues, labels, i)
      mockLevelField(issues, body, i, true)
      last++
      issues = [...issues, i]
      log.created(i)
      return { issue: full(view(i)) }
    },
    update(ref, body = {}) {
      const out = mockUpdate({ issues, labels, log, me, now }, ref, body)
      issues = out.issues
      if (out.archived) archStore.record(out.answer.issue.key, out.archived)
      return out.answer
    },
    history(ref, { includeArchived = false } = {}) { return mockHistoryOf(findAny(ref, includeArchived), log) },
    remove(ref, cascade = false) { return drop(ref, cascade) },
    archive(ref, cascade = false) { return archStore.archive(ref, cascade) },
    unarchive(ref) { return archStore.unarchive(ref) },
    label(body = {}) {
      const l = mockNewLabel(labels, body)
      labels = [...labels, l]
      return { label: { ...l } }
    },
  }
}
