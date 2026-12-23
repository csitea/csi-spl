/**
 * Issues list behaviour the page uses. Kept out of the hub client module so
 * the initial script does not carry it (the client only needs the mock and
 * the query string).
 */
import { ISSUE_STATUSES, cmpArchivedLast, matchIssue, normalizeIssue, normalizeLabel, sortIssues } from './issues.mjs'
import { storageGetJson, storageSetJson } from './prefs.mjs'
import { PANE_WIDTHS_KEY } from './pane-widths.mjs'
import { cycleSort } from './sheet-sort.mjs'

/** Prio is the number 1..5 (rdb 0055 moved the old 0 "none" to 5). */
export const ISSUE_PRIORITIES = [1, 2, 3, 4, 5]
/** The owner's numbered status labels (not translated: they are the owner's
 *  codes); the hover text is issues.status_hint.<id>. */
export const STATUS_LABEL = { eval: '01-eval', todo: '02-todo', wip: '03-wip', diss: '03-diss', blocked: '05-blocked', onhold: '06-on-hold', qas: '07-qas', done: '09-done', archived: '10-archived' }
export const statusLabel = (s) => STATUS_LABEL[s] || String(s || '')

/** Closed control text is always "Name: value", so two controls cannot read the same. */
export function controlLabel(name, value) {
  const n = String(name ?? '').trim()
  const v = String(value ?? '').trim()
  if (!n) return v
  if (!v) return n
  return n + ': ' + v
}
export const statusHintKey = (s) => `issues.status_hint.${s}`

/** Level is the row's place in the tree (rdb 0056, owner 2026-09-26, SPL-949):
 *  1 epic / feature, 2 issue, 3 subtask. The hub derives it; nobody picks it. */
export const ISSUE_LEVELS = [1, 2, 3]
export const LEVEL_SHORT = ['', '1', '2', '3']

/** Sort keys the hub answers (issues-v1 §4). priority is the default. */
export const ISSUE_SORTS = ['priority', 'level', 'deadline', 'updated', 'created']

/** i18n key: issues.level.<n>. */
export const levelKey = (l) => `issues.level.${[1, 2, 3].includes(Number(l)) ? Number(l) : 2}`

/**
 * The middle pane: one group per status in workflow order, each with its
 * sorted issues and count. Empty groups are kept (Linear shows the header
 * with 0) unless `hideEmpty`.
 */
export function groupIssues(list, { sort = 'priority', filter = {}, me = '', hideEmpty = false, by = 'status' } = {}) {
  const kept = (list || []).filter((i) => matchIssue(i, filter, me))
  /* owner, topic e65c0f60: "just a simple list" - ONE group, status '' (no header) */
  if (by === 'none') return [{ status: '', count: kept.length, issues: sortIssues(kept, sort) }]
  const groups = ISSUE_STATUSES.map((status) => {
    const issues = sortIssues(kept.filter((i) => i.status === status), sort)
    return { status, count: issues.length, issues }
  })
  return hideEmpty ? groups.filter((g) => g.count > 0) : groups
}

/**
 * owner, topic e00da93b: "just each column should have the up or down
 * triangle to show whether or not the sort is applied on this column".
 * The sheet's sortable columns; '' is the default order (Updated, newest first).
 */
export const SHEET_COLUMNS = ['key', 'title', 'status', 'priority', 'level', 'assignee', 'label', 'deadline', 'updated']
/** The sorts the hub itself answers (issues-v1 `sort=`); the rest sort here. */
const HUB_SORTS = new Set(['priority', 'level', 'deadline', 'updated', 'created'])

/** A header click: none -> ascending -> descending -> back to the default. */
export function nextSort(col, cur = { col: '', dir: '' }) {
  return cycleSort(col, cur, SHEET_COLUMNS)
}

/** ?sort=&dir= from a route query; anything unknown is the default. */
export function sortFromQuery(q = {}) {
  const one = (v) => (Array.isArray(v) ? v[0] : v)
  const col = String(one(q.sort) || '')
  const dir = String(one(q.dir) || '')
  return SHEET_COLUMNS.includes(col) && (dir === 'asc' || dir === 'desc') ? { col, dir } : { col: '', dir: '' }
}

const SORT_DIR_KIND = { deadline: 'date', updated: 'date', priority: 'num', level: 'num' }
/**
 * SPL-1596: the i18n key of a sort's direction in words, by what the column
 * holds (dates oldest/newest, numbers 1-9, text A-Z), so the phone can say
 * "Deadline, oldest first" instead of a bare arrow.
 */
export function sortDirKey(col, dir) {
  return `issues_mobile.dir_${SORT_DIR_KIND[col] || 'text'}_${dir === 'desc' ? 'desc' : 'asc'}`
}

/**
 * SPL-1181: the product default sort of the Issues list — priority ascending
 * (1 at the top), with the stable secondary order updated, newest first. A
 * person may override it PER TENANT (issues_sort, rdb 0078); with no override
 * the list opens with this.
 */
export const DEFAULT_SORT = { col: 'priority', dir: 'asc' }

/** The `sort=` sent to the hub for a sheet sort (the hub orders what it can). */
export function hubSort(s) {
  if (s && s.col) return HUB_SORTS.has(s.col) ? s.col : 'updated'
  return DEFAULT_SORT.col // no explicit sort = the product default (priority)
}

/** t1 d5d00918: the Issues list's page when the reader never picked a page size
    (SPL-6933: pages/issues.vue reads currentPageRead), Load more for the next. */
export const ISSUE_PAGE = 30

/* the sheet's columns as the hub's paged sorts (hub issues_page.go) */
const HUB_COLUMN = { key: 'number', title: 'title', status: 'status', priority: 'priority', level: 'level',
  assignee: 'assignee', label: 'label', deadline: 'deadline', updated: 'updated' }

/**
 * The hub order a sheet sort pages in (t1 d5d00918): the same column and
 * direction, so a Load more page continues the rows on screen. No column is
 * the product default (SPL-1181, sortSheet's defaultSort): `default`.
 * Assignee and label sort here by shown name and on the hub by id, and a
 * title here compares its numbers as numbers: there a Load more page may
 * interleave the held rows (they are re-sorted here as one list).
 */
export function hubOrder(s) {
  if (s && HUB_COLUMN[s.col]) return { sort: HUB_COLUMN[s.col], dir: s.dir === 'desc' ? 'desc' : 'asc' }
  return { sort: 'default', dir: 'asc' }
}

const keyNum = (k) => Number(String(k || '').replace(/^\D+-/, '')) || 0

/**
 * The Issues list's default order (SPL-1181): archived last (SPL-8992), then priority ascending, ties broken
 * by updated newest-first, then the newest key. Kept separate from the
 * explicit-column sortSheet so a header sort is unchanged.
 */
function defaultSort(rows) {
  const upd = (i) => Date.parse(i.updated_at || '') || 0
  return (rows || []).slice().sort((x, y) => {
    const arch = cmpArchivedLast(x, y)
    if (arch) return arch
    const a = Number(x.priority) || 99
    const b = Number(y.priority) || 99
    if (a !== b) return a - b
    const u = upd(y) - upd(x)
    return u !== 0 ? u : keyNum(y.key) - keyNum(x.key)
  })
}

/** Built once: `localeCompare` with options builds a collator per comparison
 *  (~x28 slower on a 500-row sort). Same options, so the same order. */
const SHEET_COLLATOR = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' })

/**
 * The sheet's rows in a column's order. `name(id)` reads an assignee's shown
 * name, `labelName(id)` a label's. Archived rows come after every live one
 * (SPL-8992), then an empty cell sorts last either way; ties
 * keep the newest key first. No column = the default order (priority
 * ascending, SPL-1181).
 */
export function sortSheet(list, s = { col: '', dir: '' }, { name = (x) => x, labelName = (x) => x } = {}) {
  const rows = (list || []).slice()
  if (!s || !s.col) return defaultSort(rows)
  const sign = s.dir === 'desc' ? -1 : 1
  const text = (a, b) => SHEET_COLLATOR.compare(String(a), String(b))
  const cell = (i) => {
    switch (s.col) {
      case 'key': return keyNum(i.key)
      case 'title': return i.title || ''
      case 'status': return i.archived_at ? ISSUE_STATUSES.length : ISSUE_STATUSES.indexOf(i.status)
      case 'priority': return Number(i.priority) || ''
      case 'level': return Number(i.level) || ''
      case 'assignee': return i.assignee ? name(i.assignee) : ''
      case 'label': return (i.labels || []).map(labelName).sort(text)[0] || ''
      case 'deadline': return Date.parse(i.deadline || '') || ''
      case 'updated': return Date.parse(i.updated_at || '') || ''
    }
    return ''
  }
  return rows.sort((x, y) => {
    const arch = cmpArchivedLast(x, y)
    if (arch) return arch
    const a = cell(x)
    const b = cell(y)
    if (a === '' && b !== '') return 1
    if (b === '' && a !== '') return -1
    let c = 0
    if (a !== '' && b !== '') c = typeof a === 'number' && typeof b === 'number' ? a - b : text(a, b)
    return c !== 0 ? c * sign : keyNum(y.key) - keyNum(x.key)
  })
}

/** The rows in on-screen order (for J / K), collapsed groups skipped. */
export function visibleOrder(groups, collapsed = {}) {
  const out = []
  for (const g of groups || []) if (!collapsed[g.status]) out.push(...g.issues)
  return out
}

/** J / K: the key after (+1) or before (-1) `current`, clamped; the first when none. */
export function stepKey(order, current, delta) {
  const keys = (order || []).map((i) => i.key)
  if (!keys.length) return ''
  const at = keys.indexOf(current)
  if (at < 0) return delta < 0 ? keys[keys.length - 1] : keys[0]
  return keys[Math.min(keys.length - 1, Math.max(0, at + delta))]
}

function markArchived(list, keys, at) {
  return (list || []).map((i) => (keys.has(i.key) ? { ...i, archived_at: i.archived_at || at, unopened: false } : i))
}

/** An `issue` frame (create / update) merged into the held list, by key; op delete drops it. */
export function applyIssueFrame(list, frame, { keepArchived = false } = {}) {
  const f = frame || {}
  if (f.type !== 'issue' || !f.issue) return list
  const next = normalizeIssue(f.issue)
  if (!next.key) return list
  /* SPL-1027 / SPL-1226: the hub's soft delete or archive - the row and every
     descendant the frame names leave every open tab unless the per-epic view
     keeps archived rows visible (SPL-7077); delete always drops them. */
  if (f.op === 'delete' || f.op === 'archive') {
    const keys = new Set([next.key, ...(Array.isArray(f.descendants) ? f.descendants : [])])
    if (f.op === 'archive' && keepArchived) return markArchived(list, keys, next.archived_at || new Date().toISOString())
    return (list || []).filter((i) => !keys.has(i.key))
  }
  const out = (list || []).slice()
  const at = out.findIndex((i) => i.key === next.key)
  /* SPL-1559: a frame is tenant-wide, so it carries no viewer's `unopened`;
     the row keeps its mark while it stays the same assignee's or the same
     reviewer's open issue (a new or reassigned row is asked for by the page,
     which also drops a mark that is no longer the viewer's: checkUnopened) */
  const was = at < 0 ? null : out[at]
  next.unopened = !!(was && was.unopened && (was.assignee === next.assignee || (was.reviewer && was.reviewer === next.reviewer)) && next.status !== 'done' && next.status !== 'diss')
  if (at < 0) out.push(next)
  else if (!out[at].updated_at || !next.updated_at || ms(next.updated_at) >= ms(out[at].updated_at)) out[at] = next
  return out
}

/** An `issue_label` frame added to the catalogue (sorted by name). */
export function applyLabelFrame(labels, frame) {
  const f = frame || {}
  if (f.type !== 'issue_label' || !f.label) return labels
  const l = normalizeLabel(f.label)
  if (!l.id || (labels || []).some((x) => x.id === l.id)) return labels
  return [...(labels || []), l].sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()) || a.id.localeCompare(b.id))
}


const ms = (s) => {
  const t = Date.parse(String(s || ''))
  return Number.isFinite(t) ? t : NaN
}

const pad = (n) => String(n).padStart(2, '0')

/**
 * The deadline for `<input type="datetime-local">`: the stored UTC instant in
 * the viewer's local time, 'YYYY-MM-DDTHH:MM'. '' when unset or unreadable.
 * `offsetMin` overrides the zone (tests); default is the browser's.
 */
export function deadlineToLocalInput(iso, offsetMin) {
  const t = ms(iso)
  if (Number.isNaN(t)) return ''
  const off = offsetMin === undefined ? -new Date(t).getTimezoneOffset() : offsetMin
  const d = new Date(t + off * 60000)
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}T${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`
}

/** SPL-8737: the hub's default deadline, creation + 7 days (store.IssueDefaultDeadline) */
export const ISSUE_DEFAULT_DEADLINE_MS = 7 * 24 * 60 * 60 * 1000

/**
 * The new-issue form's pre-filled deadline: `now` + 7 days in the viewer's
 * local time, the value the hub would set when none is given (owner, t1
 * 202e6ac5 msg 53a21d8e, SPL-8737). `offsetMin` overrides the zone (tests).
 */
export function defaultDeadlineLocal(now = Date.now(), offsetMin) {
  return deadlineToLocalInput(new Date(now + ISSUE_DEFAULT_DEADLINE_MS).toISOString(), offsetMin)
}

/**
 * The datetime-local value back to the RFC 3339 UTC string the hub stores.
 * '' clears. null when the value is not a date-time.
 */
export function localInputToDeadline(value, offsetMin) {
  const v = String(value || '').trim()
  if (!v) return ''
  const m = v.match(/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/)
  if (!m) return null
  const [, y, mo, d, h, mi, s] = m.map(Number)
  const asUTC = Date.UTC(y, mo - 1, d, h, mi, s || 0)
  const off = offsetMin === undefined ? -new Date(asUTC).getTimezoneOffset() : offsetMin
  return new Date(asUTC - off * 60000).toISOString().replace(/\.\d{3}Z$/, 'Z')
}

/** Issue detail width, stored beside the other pane widths. */
export const ISSUE_PANE_DEFAULT = 380
export const ISSUE_PANE_MIN = 280
export const ISSUE_PANE_MAX = 720

export function clampIssuePane(width, ceiling = ISSUE_PANE_MAX) {
  const cap = Number(ceiling)
  const hi = Math.max(ISSUE_PANE_MIN, Math.min(ISSUE_PANE_MAX, Number.isFinite(cap) ? cap : ISSUE_PANE_MAX))
  const n = Number(width)
  const v = Number.isFinite(n) ? Math.round(n) : ISSUE_PANE_DEFAULT
  return Math.min(hi, Math.max(ISSUE_PANE_MIN, v))
}

export function loadIssuePane(store) {
  const raw = storageGetJson(PANE_WIDTHS_KEY, null, store)
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return ISSUE_PANE_DEFAULT
  return clampIssuePane(raw.issues)
}

export function saveIssuePane(width, store) {
  const raw = storageGetJson(PANE_WIDTHS_KEY, null, store)
  const prev = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {}
  const issues = clampIssuePane(width)
  return storageSetJson(PANE_WIDTHS_KEY, { ...prev, issues }, store)
}

/** Overdue: a deadline in the past on an issue that is not done / canceled. */
export function isOverdue(issue, now = Date.now()) {
  const d = ms(issue && issue.deadline)
  return !Number.isNaN(d) && d < now && !issue.archived_at && issue.status !== 'done' && issue.status !== 'canceled'
}


/**
 * SPL-18: an epic's progress the way Linear shows a project's - done out of
 * the issues that were not canceled, 0..100 (0 when it has none).
 * @param {{ total?: number, done?: number, canceled?: number }} e
 */
export function epicProgress(e) {
  const open = (Number(e && e.total) || 0) - (Number(e && e.canceled) || 0)
  return open > 0 ? Math.round(((Number(e && e.done) || 0) * 100) / open) : 0
}

const SPEC_PREFIX = /^\s*Spec\s+\d+\s*[-:]\s*(?:Spec\s+\d+\s*[-:]\s*)?/i
/** SPL-6685: the epics panel shows a row's title without a leading
    "Spec NNN - " (nor a doubled "Spec NNN - Spec NNN: "); display only, the
    stored title and the row tooltip keep it. A title that is only the prefix
    stays as it is.
 */
export function epicDisplayTitle(title) {
  const s = typeof title === 'string' ? title : ''
  const rest = s.replace(SPEC_PREFIX, '')
  return rest.trim() ? rest : s
}

/* Owner, 2026-09-26 (topic 32a56460): "there should not be am and pm, the
   clock should be 24 hours based, but start from 7 and end till 22". The
   deadline is a date field plus a 24-hour time picker. */
export const DEADLINE_FIRST_HOUR = 7
export const DEADLINE_LAST_HOUR = 22
export const DEADLINE_STEP_MIN = 15
/** The time a deadline gets when only its date is picked. */
export const DEADLINE_DEFAULT_TIME = '09:00'

/**
 * The picker's times, 'HH:MM' 24-hour, 07:00 .. 22:00 every 15 minutes.
 * `keep` (the stored time, e.g. an agent's 23:30) is added in order when it
 * is outside that set, so opening an issue never drops its time.
 */
export function deadlineTimes(keep = '') {
  const out = []
  for (let m = DEADLINE_FIRST_HOUR * 60; m <= DEADLINE_LAST_HOUR * 60; m += DEADLINE_STEP_MIN) {
    out.push(`${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`)
  }
  if (/^\d{2}:\d{2}$/.test(keep) && !out.includes(keep)) {
    out.push(keep)
    out.sort()
  }
  return out
}

/** 'YYYY-MM-DDTHH:MM' (local) -> { date, time }; '' -> both ''. */
export function splitLocal(local) {
  const m = String(local || '').match(/^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})/)
  return m ? { date: m[1], time: m[2] } : { date: '', time: '' }
}

/**
 * owner, topic 778ad161: the deadline is a calendar control that shows and
 * takes YYYY-MM-DD HH:MM, whatever the browser locale. The field's text for a
 * local 'YYYY-MM-DDTHH:MM' value; '' when unset.
 */
export function deadlineText(local) {
  const { date, time } = splitLocal(local)
  return date ? `${date} ${time}` : ''
}

/**
 * What a person typed into the deadline field -> local 'YYYY-MM-DDTHH:MM'.
 * Takes 'YYYY-MM-DD HH:MM', 'YYYY-MM-DDTHH:MM', a one-digit hour, or a bare
 * day (then `defaultTime`). '' clears; null when it is not a real day and a
 * 24-hour time.
 */
export function parseDeadlineText(text, defaultTime = DEADLINE_DEFAULT_TIME) {
  const v = String(text || '').trim()
  if (!v) return ''
  const m = v.match(/^(\d{4})-(\d{2})-(\d{2})(?:[ T]+(\d{1,2}):(\d{2}))?$/)
  if (!m) return null
  const [, y, mo, d, h, mi] = m
  const day = new Date(Date.UTC(+y, +mo - 1, +d))
  if (+mo < 1 || +mo > 12 || day.getUTCFullYear() !== +y || day.getUTCMonth() !== +mo - 1 || day.getUTCDate() !== +d) return null
  if (h === undefined) return joinLocal(`${y}-${mo}-${d}`, defaultTime)
  if (+h > 23 || +mi > 59) return null
  return `${y}-${mo}-${d}T${String(h).padStart(2, '0')}:${mi}`
}

/** 'YYYY-MM' of a local 'YYYY-MM-DD...' value, else of `today` ('YYYY-MM-DD'). */
export function monthOf(local, today) {
  const m = String(local || '').match(/^(\d{4}-\d{2})/) || String(today || '').match(/^(\d{4}-\d{2})/)
  return m ? m[1] : ''
}

/** 'YYYY-MM' moved by `delta` months. */
export function shiftMonth(ym, delta) {
  const [y, m] = String(ym).split('-').map(Number)
  const d = new Date(Date.UTC(y, m - 1 + delta, 1))
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`
}

/**
 * The calendar's month: 6 weeks of 7 days, Monday first, so the grid never
 * changes height. Each day is { date: 'YYYY-MM-DD', day: n, inMonth }.
 */
export function monthGrid(ym) {
  const [y, m] = String(ym).split('-').map(Number)
  const first = new Date(Date.UTC(y, m - 1, 1))
  const lead = (first.getUTCDay() + 6) % 7
  const weeks = []
  for (let w = 0; w < 6; w++) {
    const row = []
    for (let i = 0; i < 7; i++) {
      const d = new Date(Date.UTC(y, m - 1, 1 - lead + w * 7 + i))
      const date = `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}-${String(d.getUTCDate()).padStart(2, '0')}`
      row.push({ date, day: d.getUTCDate(), inMonth: d.getUTCMonth() === m - 1 })
    }
    weeks.push(row)
  }
  return weeks
}

/** date + time -> 'YYYY-MM-DDTHH:MM' (local); no date -> '' (clears). */
export function joinLocal(date, time) {
  const d = String(date || '').trim()
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d)) return ''
  const t = /^\d{2}:\d{2}$/.test(String(time || '')) ? time : DEADLINE_DEFAULT_TIME
  return `${d}T${t}`
}
