/**
 * Spec 153 3.2 (build row B4, SPL-3215; owner HUM-10, prd t1 5e7b15c9, msgs
 * 5949d68e and 5c7d1395): Monitoring -> Lanes over GET
 * /v1/operator/fleet-lanes (hub internal/hub/fleet_lanes_view.go, B3). The
 * body as a view, the 60 s poll, the row's links and the mock answer.
 *
 * The hub decides which lanes are active (decision P1) and sorts them newest
 * write first; this file drops junk, never re-filters. A table with no sort
 * shows prio ascending, the hub's order within a prio (3.34).
 *
 * Only the Lanes page and the lazy spool client import this file, so none of
 * it rides the initial JS (ci_initial_gzip_kb, case C20). Node tests import it.
 */

import { mockRefused } from './act-as-mock.mjs'
import { isoSeconds } from './iso-seconds.mjs'
import { lagSeconds, mockForbidden, TOKENS_MOCK_OPERATOR_KEY } from './monitoring-tokens.mjs'
import { emptySheetFilters, nextSheetSort, sheetFiltersActive, sheetRowMatches } from './column-sheet.mjs'

/** Polling while the tab is open and the browser tab visible (decision P4). */
export const LANES_POLL_MS = 60000
/** Lag after which the data is amber (1.5x the timer) and red (3x), as Tokens. */
const LANES_STALE_AMBER_S = 90
const LANES_STALE_RED_S = 180
/** e2e opt-in (mock only): '' = three lanes, 'empty' = none active, 'topics' =
 *  the three plus a fourth on c-085's topic (Monitoring -> Topics, SPL-4421),
 *  'links' = the three plus the ids an agent writes (SPL-4798): a
 *  dispatch-<topic8> task, SPL-4791 + DVN-3 keys and lane (c)'s `unknown`,
 *  'queue' = the three plus three queued asks (3.31, SPL-6817), 'pipeline'
 *  = the three plus three ended lanes, one at each of feature, done and
 *  ended (3.32, SPL-6827), 'many_keys' = the three plus a lane with
 *  twelve issue keys (3.36, SPL-6996), 'windows' = the three plus a lane
 *  with no window and two windows with no lane (3.41, SPL-9611), 'silent' =
 *  the three plus two, box-a's newest report 20 minutes old (3.41, SPL-9611). */
export const LANES_MOCK_KEY = 'spool.mock.fleet_lanes'
/** The mock's operator admin is the Tokens tab's (the same key shows both tabs). */
export const LANES_MOCK_OPERATOR_KEY = TOKENS_MOCK_OPERATOR_KEY

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const KEY_RE = /^[A-Z][A-Z0-9]{1,9}-[1-9][0-9]{0,8}$/
const SHA_RE = /^[0-9a-f]{40}$/
const str = (v) => (typeof v === 'string' ? v : '')
const int = (v) => (Number.isFinite(Number(v)) && Number(v) >= 0 ? Math.trunc(Number(v)) : 0)
/** An issue prio, 1 (highest) .. 5; 0 = none (spec 153 3.14). */
const prio = (v) => { const n = int(v); return n >= 1 && n <= 5 ? n : 0 }

/**
 * The hub's answer as the page's view, in the hub's order. A row without an
 * agent id is dropped (but a queued ask and a named agent with no id); an issue without a key is dropped. Every row keeps
 * the workspace it belongs to (spec 153 3.8: name, else id) and whether it
 * is a role seat (3.11).
 * @param {unknown} body
 */
export function fleetLanesOf(body) {
  const b = body && typeof body === 'object' ? /** @type {Record<string, any>} */ (body) : {}
  /* 3.31 (SPL-6817): a queued row has no agent yet; its ask id names it.
     3.41.4 (SPL-9721): an agent its box reports with no id has a plain name */
  const named = (l) => str(l.agent_id) || (str(l.state) === 'queued' && str(l.ask_id)) || (l.no_lane_row === true && str(l.brief))
  const lanes = (Array.isArray(b.lanes) ? b.lanes : []).filter((l) => l && typeof l === 'object' && named(l)).map((l) => ({
    agentId: str(l.agent_id),
    workspace: str(l.workspace),
    workspaceName: str(l.workspace_name) || str(l.workspace),
    box: str(l.agent_box),
    vendor: str(l.vendor),
    scope: str(l.scope),
    topicId: str(l.topic_id),
    topicTitle: str(l.topic_title),
    /* SPL-4421: the topic's channel, for Monitoring -> Topics; '' until the hub sends it */
    topicChannel: str(l.topic_channel),
    /* spec 153 3.39: what this lane works on, its own key; a reviewer's row
       first names the issue it reviews (review: true), the author's */
    issues: (Array.isArray(l.issues) ? l.issues : []).filter((i) => i && typeof i === 'object' && str(i.key))
      .map((i) => ({ key: str(i.key), status: str(i.status), priority: prio(i.priority), review: i.review === true })),
    /* spec 153 3.14: the highest prio among the issues (1 highest); 0 = none
       (a hub before the addendum); the addendum's hub always sends one, with
       its source: issue, role (a role seat's 1) or owner_default (the 3) */
    priority: prio(l.priority),
    prioritySource: str(l.priority_source),
    /* spec 153 3.12: the issue the lane came from; null for none, never a guess */
    originIssue: l.origin_issue && typeof l.origin_issue === 'object' && str(l.origin_issue.key)
      ? { key: str(l.origin_issue.key), status: str(l.origin_issue.status) } : null,
    updatedAt: str(l.updated_at),
    ageS: int(l.age_s),
    lastActive: str(l.last_active),
    state: str(l.state) || 'live',
    /* spec 153 3.11: a role seat names no topic and no issue by design */
    roleSeat: l.role_seat === true,
    /* 3.41 (SPL-9611): a window its box reports with no lane row */
    noLaneRow: l.no_lane_row === true,
    /* 3.31 (SPL-6817): a queued row's ask, its place in the placer's line
       (n of queueLen, the numbers do_spl_spawn_queue prints), its class, its
       discussion; prioSet = this reader may set that discussion's priority,
       else prioLock says why not; prioVia 'ask' (SPL-8677): the control
       sets the ask's own priority instead */
    askId: str(l.ask_id),
    position: int(l.position),
    queueLen: int(l.queue_len),
    class: str(l.class),
    discussion: str(l.discussion),
    prioSet: l.prio_set === true,
    prioLock: QUEUE_PRIO_LOCKS.includes(str(l.prio_lock)) ? str(l.prio_lock) : '',
    prioVia: str(l.prio_via) === 'ask' ? 'ask' : '',
    /* 3.32 (SPL-6827): an ended lane's landed commit (done, feature) and the
       release that carries it (feature); '' for none */
    landedSha: SHA_RE.test(str(l.landed_sha)) ? str(l.landed_sha) : '',
    release: str(l.release),
    /* 3.8 (SPL-8006): a queued row's brief slug, its id until it has an agent;
       the operator route only, '' elsewhere */
    brief: str(l.brief),
  }))
  /* 3.41 (SPL-9611): each box's newest window report; [] from an older hub and the workspace route */
  const boxes = (Array.isArray(b.boxes) ? b.boxes : []).filter((x) => x && typeof x === 'object' && str(x.box) && Number.isFinite(Date.parse(str(x.reported_at))))
    .map((x) => ({ box: str(x.box), reportedAt: str(x.reported_at), fresh: x.fresh !== false }))
  return { asOf: str(b.as_of), fleet: str(b.fleet), lanes, boxes }
}

/**
 * The Lanes page's own state for a `live` lane of a box that stopped
 * reporting (3.41, SPL-9611). Never sent by the hub, set by lanesPageView.
 */
export const LANE_STATE_NO_REPORT = 'no_report'

/**
 * The view as the Lanes page shows it (3.41, SPL-9611): `silent` names the
 * boxes whose newest report is stale, and their `live` lanes read `no_report`.
 * Every other state, and a lane of a box not in `boxes`, stays as sent.
 * @param {ReturnType<typeof fleetLanesOf>} view
 */
export function lanesPageView(view) {
  const silent = view.boxes.filter((b) => !b.fresh)
  const names = new Set(silent.map((b) => b.box))
  const lanes = view.lanes.map((l) => (l.state === 'live' && names.has(l.box) ? { ...l, state: LANE_STATE_NO_REPORT } : l))
  return { ...view, lanes, silent }
}

/** A report's time in UTC, the same for every reader: `06:50Z`, with its date when that is not the answer's day. */
export function boxReportTime(reportedAt, asOf) {
  const at = new Date(reportedAt).toISOString()
  const ref = timeOf(asOf)
  const hm = at.slice(11, 16) + 'Z'
  return ref !== null && new Date(ref).toISOString().slice(0, 10) === at.slice(0, 10) ? hm : at.slice(0, 10) + ' ' + hm
}

/**
 * An Issues cell entry's text (spec 153 3.39): the key, or "review of <key>"
 * for the issue a reviewer reviews. The page passes `reviewOf`: its key
 * literal here would pull the string into the first screen (ci_home_gzip_kb).
 * @param {{ key: string, review?: boolean }} issue
 * @param {(key: string) => string} reviewOf
 */
export function laneIssueText(issue, reviewOf) {
  return issue.review ? reviewOf(issue.key) : issue.key
}

/** The agent as the row names it: id@box (no box: the id alone); a queued row has none yet. */
export function laneName(lane) {
  return lane.box ? lane.agentId + '@' + lane.box : lane.agentId
}

/**
 * The id cell (3.8, SPL-8006): the agent, else a queued row's brief slug or
 * the plain name of an agent with no id (3.41.4, SPL-9721); '' = a dash.
 */
export function laneIdText(lane) {
  return lane.agentId ? laneName(lane) : str(lane.brief) || laneName(lane)
}

/* ---- 3.31 (SPL-6817; owner HUM-10, t1 e3ea5f2a, msgs 8d7bc6e7, be086799,
   0e6807c8, 3d965dcf "Lanes is the only view"): the queue in the Lanes
   table. A queued row shows its place in the line and, for whoever may set
   its discussion's priority, a 1..5 control on it (the call that exists:
   PUT /v1/topics/{discussion}/priority). */

/** Why a row's prio is read only (hub lanes_queue_prio.go); role_seat: a live role seat (3.34). */
const QUEUE_PRIO_LOCKS = Object.freeze(['no_discussion', 'other_workspace', 'not_allowed', 'operator_queue', 'role_seat'])
/** Where a queued row's prio comes from (store AskPrioOwn, AskPrioDiscussion, AskPrioBrief, AskPrioDefault). */
const QUEUE_PRIO_SOURCES = Object.freeze(['own', 'discussion', 'brief', 'default'])

/** A row's key in the table: a queued row's ask, a lane's id@box, an id-less agent's name@box (3.41.4). */
export function laneRowKey(lane) {
  if (!lane.askId && !lane.agentId && lane.brief) return 'name:' + lane.brief + '@' + lane.box
  return lane.askId && !lane.agentId ? 'ask:' + lane.askId : lane.agentId + '@' + lane.box
}

/** The Position cell: `n/total` for a queued row with a place, '' for any other row. */
export function lanePositionText(lane) {
  return laneState(lane) === 'queued' && lane.position > 0 ? lane.position + '/' + (lane.queueLen || lane.position) : ''
}

/* ---- 3.34 (SPL-6994; owner HUM-10, t1 202514b9, msgs c25f5951 "also the
   live rows in the lanes must have setable priority" and 9053d274): a live
   row's Prio is the same control, on its topic; the hub's PUT follows the
   topic's priority to its issues, and so to the lane. */

/** Whether the row's prio is a control for this reader: a queued or open row the hub opened, never a role seat. */
export function lanePrioSettable(lane) {
  return (laneState(lane) === 'queued' || laneOpen(lane)) && !lane.roleSeat && lane.prioSet === true && (!!lane.discussion || lanePrioViaAsk(lane))
}

/**
 * SPL-8677 (owner HUM-10, t1 5f8f3c32, msg 801c58c3): a queued row whose
 * discussion is another workspace's topic, opened to an admin of the
 * operator workspace (prio_via ask): its control sets the request's own
 * priority, PUT /v1/operator/fleet-asks/{ask_id}/priority, not its
 * discussion's.
 */
export function lanePrioViaAsk(lane) {
  return laneState(lane) === 'queued' && lane.prioVia === 'ask' && !!lane.askId
}

/* ---- spec 179 3.4 (SPL-7196; owner HUM-10, t1 8ed88c16: "the status
   should be paused / on-hold", "available to be changed from the status
   ... queued and paused are different statuses"; poll f2c4a1ff = A): a
   lane of a paused discussion reads paused, and its State cell sets
   paused <-> live through the discussion's Pause / Resume (PUT / DELETE
   /v1/topics/{id}/pause), never a write of the row: every lane of that
   discussion follows. */

/** The states a lane's State control offers. */
export const LANE_SET_STATES = Object.freeze(['live', 'paused'])

/** An open lane: live, paused or on a box that stopped reporting (not queued, ended or done). */
export function laneOpen(lane) {
  return ['live', 'paused', LANE_STATE_NO_REPORT].includes(laneState(lane))
}

/**
 * Whether the row's State is a control for this reader: an open lane of a
 * discussion the hub opened to the reader (prio_set: the same gate as the
 * pause, the archive policy, spec 179 3.1), never a role seat, nor a lane
 * whose box stopped reporting: the control would have to read Live (3.41).
 */
export function laneStateSettable(lane) {
  return laneOpen(lane) && laneState(lane) !== LANE_STATE_NO_REPORT && !lane.roleSeat && lane.prioSet === true && !!lane.discussion
}

/** The open lanes of `discussion` among `lanes`: the ones its Pause or Resume moves. */
export function laneDiscussionLanes(lanes, discussion) {
  return discussion ? lanes.filter((l) => l.discussion === discussion && laneOpen(l)).length : 0
}

/**
 * After a set of `n` and the table read again: why the row's prio is not `n`,
 * or null when it is (or the row is gone). A lane's prio is its own issue's
 * (3.14, 3.39), so that issue may hold it: `key` names the one at the
 * lane's prio, '' when none of its issues carries it.
 * @param {{ priority?: number, issues?: { key: string, priority?: number }[] } | null | undefined} lane
 * @param {number} n
 * @returns {{ prio: number, key: string } | null}
 */
export function lanePrioHeld(lane, n) {
  if (!lane || !lane.priority || lane.priority === n) return null
  const holder = (lane.issues || []).find((i) => i.priority === lane.priority)
  return { prio: lane.priority, key: holder ? holder.key : '' }
}

/**
 * The key of the Prio cell's title: a queued row's lock reason, else where
 * its prio comes from; a live row's owner default (3.14); null for none.
 * @param {{ state?: string, prioSet?: boolean, prioLock?: string, prioritySource?: string }} lane
 * @returns {string | null}
 */
export function lanePrioTitleKey(lane) {
  if (laneState(lane) === 'queued') {
    if (!lane.prioSet && lane.prioLock) return 'monitoring.lanes.prio_lock_' + lane.prioLock
    if (lanePrioViaAsk(lane)) return 'monitoring.lanes.prio_via_ask'
    return QUEUE_PRIO_SOURCES.includes(str(lane.prioritySource)) ? 'monitoring.lanes.prio_source_' + lane.prioritySource : null
  }
  if (laneOpen(lane) && !lane.prioSet && lane.prioLock) {
    return lane.prioLock === 'no_discussion' ? 'monitoring.lanes.prio_live_lock_no_discussion' : 'monitoring.lanes.prio_lock_' + lane.prioLock
  }
  return lane.prioritySource === 'owner_default' ? 'monitoring.lanes.prio_owner_default' : null
}

/* ---- 3.32 (SPL-6827; owner HUM-10, t1 e3ea5f2a, msg 97314c6b: "a single
   line which shows how the ideas and discussoins are assigned to topics and
   issues and get done and result into features"): a lane that ended within
   the window stays a row, at feature (its landed commit is in a release),
   done (landed, in no release yet) or ended (nothing landed). */

/** The query key of the ended window, in hours; the URL keeps it as the filters. */
const LANES_ENDED_QUERY = 'ended'
/** The window's choices, in hours: none (the default, SPL-7079), a day, three days, the hub's 7-day most. */
export const LANES_ENDED_CHOICES = Object.freeze(['0', '24', '72', '168'])
const LANES_ENDED_DEFAULT = '0'

/**
 * The ended window a route query names, one of LANES_ENDED_CHOICES; any
 * other value reads as the default, so a bad link never blanks the page.
 * @param {Record<string, unknown>} [q]
 */
export function lanesEndedOf(q = {}) {
  const v = q[LANES_ENDED_QUERY]
  const s = String((Array.isArray(v) ? v[0] : v) ?? '')
  return LANES_ENDED_CHOICES.includes(s) ? s : LANES_ENDED_DEFAULT
}

/**
 * The query for an ended window over `base`: the default writes no
 * parameter; every other parameter is kept.
 * @param {string} ended
 * @param {Record<string, string>} [base]
 * @returns {Record<string, string>}
 */
export function lanesEndedQuery(ended, base = {}) {
  const out = { ...base }
  delete out[LANES_ENDED_QUERY]
  if (ended !== LANES_ENDED_DEFAULT && LANES_ENDED_CHOICES.includes(ended)) out[LANES_ENDED_QUERY] = ended
  return out
}

/** The release page of a row's landed commit, '' for none. */
export function laneLandedPath(lane) {
  return lane.landedSha ? '/releases/' + lane.landedSha : ''
}

/** The release page of a row's release, '' for none. */
export function laneReleasePath(lane) {
  return lane.release ? '/releases/' + encodeURIComponent(lane.release) : ''
}

/** lane (c)'s value for an old row's discussion or issue: stays text (SPL-4798). */
export const LANE_UNKNOWN = 'unknown'
/* a spool dispatch task, dispatch-<topic8> (the hub stores it as sent) */
const TASK_RE = /^dispatch-[0-9a-f]{8}$/i

/**
 * SPL-4798 (owner HUM-10, t1 0c2d08a2, msg ea369ab0: "a renderer on the
 * page ... which continas those to links"): the typed ref (utils/note-links.mjs,
 * the one renderer of `type:id` objects) a lane's discussion names, or null
 * (it stays text). A topic uuid opens on the lane's workspace host; a uuid
 * the hub found in no workspace and sent no title for (workspace = the page's
 * own) names nothing, so it stays text. `dispatch-<topic8>` is a spool task
 * of the page's workspace. The trigger is render time, not the row write:
 * every row already written, by any writer, links the same way, and the host
 * comes from the env at render (no host is stored in a row).
 * @param {{ topicId: string, topicTitle?: string, workspace?: string }} lane
 * @param {string} pageTenant the workspace that answered the read
 * @returns {{ kind: 'topic', workspace_id: string, ref: string } | null}
 */
export function laneTopicRef(lane, pageTenant) {
  const id = str(lane && lane.topicId).trim()
  const page = str(pageTenant)
  const ws = str(lane && lane.workspace) || page
  if (!id || id.toLowerCase() === LANE_UNKNOWN || !ws) return null
  if (TASK_RE.test(id)) return { kind: 'topic', workspace_id: page || ws, ref: id.toLowerCase() }
  if (!UUID_RE.test(id)) return null
  if (!str(lane.topicTitle) && ws === page) return null
  return { kind: 'topic', workspace_id: ws, ref: id.toLowerCase() }
}

/**
 * The typed ref a lane's issue key names, or null (text). A key the hub sent
 * a status for is the page's workspace's; a key with none is another
 * prefix: it opens in the lane's workspace when that is not the page's (the
 * hub placed the lane there), else it stays text. `unknown` stays text.
 * @param {{ key: string, status?: string }} issue
 * @param {{ workspace?: string }} lane
 * @param {string} pageTenant
 * @returns {{ kind: 'issue', workspace_id: string, ref: string } | null}
 */
export function laneIssueRef(issue, lane, pageTenant) {
  const key = str(issue && issue.key).trim()
  const page = str(pageTenant)
  if (!KEY_RE.test(key)) return null
  if (str(issue.status)) return page ? { kind: 'issue', workspace_id: page, ref: key } : null
  const ws = str(lane && lane.workspace)
  return ws && ws !== page ? { kind: 'issue', workspace_id: ws, ref: key } : null
}

/** the statuses a hold moves to onhold; done, diss, qas and onhold stay (spl_lane_issue_close) */
const LANE_HOLD_FROM = ['eval', 'todo', 'wip', 'blocked']

/**
 * SPL-6895 (owner msg 255b1d71): the keys a lane's "Pause / set on-hold"
 * moves to onhold: its issues the hub answered with a status (so they are
 * this page's workspace, laneIssueRef) and still open. paused, the alias, is
 * read as onhold and stays. The issue a reviewer reviews is its author's
 * (3.39): a reviewer's pause never holds it.
 * @param {{ issues?: { key: string, status?: string, review?: boolean }[] }} lane
 * @returns {string[]}
 */
export function laneHoldKeys(lane) {
  const seen = new Set()
  for (const i of (lane && Array.isArray(lane.issues) ? lane.issues : [])) {
    const key = str(i && i.key).trim()
    if (KEY_RE.test(key) && LANE_HOLD_FROM.includes(str(i.status)) && i.review !== true) seen.add(key)
  }
  return [...seen]
}

/** Whole minutes from an ISO time to the answer's as_of; null when either is missing. */
export function minutesAgo(at, asOf) {
  const ref = Date.parse(str(asOf))
  if (!Number.isFinite(ref) || !str(at)) return null
  const s = lagSeconds(at, ref)
  return Number.isFinite(s) ? Math.floor(s / 60) : null
}

/** The stale marker for a lag in seconds: 'ok' up to 90 s, 'amber' up to 180 s, then 'red'. */
export function lanesStaleLevel(lagS) {
  if (!Number.isFinite(Number(lagS))) return 'red'
  const v = Number(lagS)
  if (v > LANES_STALE_RED_S) return 'red'
  if (v > LANES_STALE_AMBER_S) return 'amber'
  return 'ok'
}

/* ---- sort and filter (SPL-3887; owner HUM-10, t1 31f6f470, msgs 1eedefed
   and 08b25696: "the lanes listing in the monitoring section must be
   sortable and filterable", the same controls as the issues listing). The
   header button is the Issues sheet's (components/SheetSortButton.vue, the
   cycle utils/sheet-sort.mjs); no sort = the hub's order, newest write first. */

/**
 * SPL-5276 (owner HUM-10, t1 e1e97af9, msg 7ccb6bfa: "Sorting and filtering
 * in lanes should behave exactly as sorting and filtering for the event
 * log"): the sheet is the Event log's column sheet (utils/column-sheet.mjs,
 * components/SheetHead.vue and SheetPhoneBar.vue). Every column sorts by its
 * name and has one filter under it: a text column keeps the lanes whose cell
 * holds the text, a choice column the lanes equal to the value picked. The
 * two times pick an age (within 1 h, within 24 h, older), as the Updated
 * filter did; the free-text box over four columns is gone, each column has
 * its own.
 * @type {readonly { col: string, key: string, kind: 'text' | 'choice', words?: 'date' | 'num' | 'text' }[]}
 */
export const LANE_SHEET_COLUMNS = Object.freeze([
  /* 3.36 (SPL-6996; owner HUM-10, t1 5b4dde68, msgs d9cca925 and 53805809):
     Workspace first, Scope last; the Position header reads "pos" (msg 7e138740) */
  { col: 'workspace', key: 'sidebar.tenant', kind: 'choice' },
  { col: 'agent', key: 'monitoring.tokens.col_agent', kind: 'text' },
  { col: 'box', key: 'monitoring.lanes.col_box', kind: 'choice' },
  { col: 'priority', key: 'issues.field_priority', kind: 'choice', words: 'num' },
  { col: 'vendor', key: 'monitoring.tokens.col_vendor', kind: 'choice' },
  { col: 'state', key: 'monitoring.lanes.col_state', kind: 'choice' },
  { col: 'position', key: 'monitoring.lanes.col_position_short', kind: 'text', words: 'num' },
  { col: 'topic', key: 'issues.discussion', kind: 'text' },
  { col: 'issues', key: 'issues.title', kind: 'text' },
  { col: 'origin', key: 'monitoring.lanes.col_origin_issue', kind: 'text' },
  { col: 'landed', key: 'monitoring.lanes.col_landed', kind: 'text' },
  { col: 'release', key: 'monitoring.lanes.col_release', kind: 'text' },
  { col: 'updated', key: 'monitoring.lanes.col_updated', kind: 'choice', words: 'date' },
  { col: 'active', key: 'monitoring.tokens.col_last', kind: 'choice', words: 'date' },
  { col: 'scope', key: 'monitoring.lanes.col_scope', kind: 'text' },
])

/** The sortable columns, in the table's order. */
export const LANE_COLUMNS = LANE_SHEET_COLUMNS.map((c) => c.col)

/**
 * 3.34 (owner HUM-10, t1 b9e4d0f4, msg 72f12378: "it should be also sorted
 * by default by prio as follows"): a URL with no sort shows Prio ascending,
 * 1 first, as `?sort=priority&dir=asc`; ties keep the hub's order.
 */
const LANES_DEFAULT_ORDER = Object.freeze({ col: 'priority', dir: 'asc' })

/** The phone bar's words for no sort: Prio, 1-9 (LANES_DEFAULT_ORDER). */
export const LANES_DEFAULT_SORT = Object.freeze({ colKey: 'issues.field_priority', dirKey: 'issues_mobile.dir_num_asc' })

/** The age filter: written within 1 h, within 24 h, or longer ago. */
export const LANE_AGES = ['1h', '24h', 'older']
const AGE_S = { '1h': 3600, '24h': 86400 }

/** The columns whose filter picks an age. */
export const LANE_AGE_COLUMNS = ['updated', 'active']

/** No filter: every lane shows (one empty filter per column). */
export const LANES_NO_FILTER = Object.freeze(emptySheetFilters(LANE_SHEET_COLUMNS))

/**
 * The default State filter (SPL-9611, spec 153 3.41.2): the open lanes (live,
 * paused, no_report) and the `no_window` ones together, so the default list shows
 * a lane whose agent has no window or whose box stopped reporting. Never sent by the hub; a state picked by hand,
 * Live included, keeps only that state.
 */
export const LANE_STATE_DEFAULT = 'live:no_window'

/** The first-load preset (SPL-7079): State = live and no window (plus the reader's workspace when known). */
export const LANES_DEFAULT_FILTERS = Object.freeze({ ...LANES_NO_FILTER, state: LANE_STATE_DEFAULT })

/**
 * The default filter row for `workspace` ('' when unknown), or all lanes for a `?lane=` deep link.
 * @param {string} [workspace]
 * @param {boolean} [deepLink]
 * @returns {Record<string, string>}
 */
export function lanesDefaultFilters(workspace = '', deepLink = false) {
  if (deepLink) return { ...LANES_NO_FILTER }
  const ws = str(workspace).trim()
  return ws ? { ...LANES_DEFAULT_FILTERS, workspace: ws } : { ...LANES_DEFAULT_FILTERS }
}

/**
 * True when any filter differs from `defaults` (so Clear filters has something to reset).
 * @param {Readonly<Record<string, string>>} f
 * @param {Readonly<Record<string, string>>} [defaults]
 * @returns {boolean}
 */
export function lanesFiltersCustomized(f, defaults = LANES_DEFAULT_FILTERS) {
  return LANE_SHEET_COLUMNS.some((c) => String((f && f[c.col]) || '').trim() !== String((defaults && defaults[c.col]) || '').trim())
}

/** A lane's state; a hub without the field sends live lanes only. */
export function laneState(lane) {
  return str(lane.state) || 'live'
}

const timeOf = (iso) => {
  const t = Date.parse(str(iso))
  return Number.isFinite(t) ? t : null
}

/** What a column sorts by: a time in ms, else text; null = empty (always last). */
function sortValue(lane, col) {
  switch (col) {
    case 'agent': return laneIdText(lane)
    case 'state': return laneState(lane)
    case 'priority': return lane.priority || null
    case 'position': return laneState(lane) === 'queued' && lane.position > 0 ? lane.position : null
    case 'topic': return lane.topicTitle || lane.topicId || null
    case 'issues': return lane.issues.length ? lane.issues[0].key : null
    case 'origin': return lane.originIssue ? lane.originIssue.key : null
    case 'landed': return lane.landedSha || null
    case 'release': return lane.release || null
    case 'updated': return timeOf(lane.updatedAt)
    case 'active': return timeOf(lane.lastActive)
    case 'workspace': return lane.workspaceName || null
    default: return str(lane[col]) || null
  }
}

/**
 * Rows in a sheet sort ({ col: '', dir: '' } = the given order), by
 * `valueOf(row, col)`: a time in ms, else text; null = empty. Text compares
 * as words with numbers (c-9 before c-10); times oldest first when
 * ascending. An empty cell sorts last either way; ties keep the given order.
 * The Lanes and Topics sheets share it (SPL-4421).
 * @template T
 * @param {T[]} rows
 * @param {{ col: string, dir: string }} sort
 * @param {string[]} columns the sortable columns
 * @param {(row: T, col: string) => string | number | null} valueOf
 * @returns {T[]}
 */
export function sortRowsBy(rows, sort, columns, valueOf) {
  if (!sort || !columns.includes(sort.col)) return rows.slice()
  const sign = sort.dir === 'desc' ? -1 : 1
  const keyed = rows.map((r, i) => ({ r, i, v: valueOf(r, sort.col) }))
  keyed.sort((a, b) => {
    if (a.v === null || b.v === null) return a.v === b.v ? a.i - b.i : a.v === null ? 1 : -1
    const c = typeof a.v === 'number' && typeof b.v === 'number' ? a.v - b.v : String(a.v).localeCompare(String(b.v), undefined, { numeric: true, sensitivity: 'base' })
    return c === 0 ? a.i - b.i : sign * c
  })
  return keyed.map((k) => k.r)
}

/**
 * The sort the table shows: the one the URL names, else LANES_DEFAULT_ORDER.
 * @param {{ col: string, dir: string } | null | undefined} sort
 * @returns {{ col: string, dir: string }}
 */
export function laneSortShown(sort) {
  return sort && LANE_COLUMNS.includes(sort.col) && (sort.dir === 'asc' || sort.dir === 'desc') ? sort : LANES_DEFAULT_ORDER
}

/**
 * A column name's click from the sort shown: ▲, ▼, then back to the default
 * (stored as no sort, so the URL stays clean). From the default, Prio goes
 * ▼ at once: ▲ is what it already shows.
 * @param {string} col
 * @param {{ col: string, dir: string } | null | undefined} sort
 * @returns {{ col: string, dir: string }}
 */
export function nextLaneSort(col, sort) {
  const out = nextSheetSort(col, laneSortShown(sort), LANE_SHEET_COLUMNS)
  return out.col === LANES_DEFAULT_ORDER.col && out.dir === LANES_DEFAULT_ORDER.dir ? { col: '', dir: '' } : out
}

/**
 * The lanes in a sheet sort; { col: '', dir: '' } = LANES_DEFAULT_ORDER (3.34).
 * @template T
 * @param {T[]} lanes
 * @param {{ col: string, dir: string }} sort
 * @returns {T[]}
 */
export function sortLanes(lanes, sort) {
  return sortRowsBy(lanes, laneSortShown(sort), LANE_COLUMNS, sortValue)
}

/** Whether a row's ageS is in an age filter ('' = any); Topics reuses it. */
export function ageMatches(lane, age) {
  if (!age) return true
  const s = Number(lane.ageS)
  if (age === 'older') return s >= AGE_S['24h']
  return s < AGE_S[age]
}

/** A text column's words (the cell as shown, its id too). */
function laneText(lane, col) {
  switch (col) {
    case 'agent': return laneIdText(lane)
    case 'topic': return [lane.topicTitle, lane.topicId].filter(Boolean).join(' ')
    case 'issues': return lane.issues.map((i) => i.key).join(' ')
    case 'origin': return lane.originIssue ? lane.originIssue.key : ''
    case 'landed': return lane.landedSha
    case 'position': return lanePositionText(lane)
    default: return str(lane[col])
  }
}

/** A choice column's value: the box, prio (1..5), vendor, state or workspace id. */
function laneChoice(lane, col) {
  if (col === 'state') return laneState(lane)
  if (col === 'priority') return lane.priority ? String(lane.priority) : ''
  return str(lane[col])
}

/** Seconds from the lane's last token minute to the answer's as_of; null for none. */
function activeSeconds(lane, asOf) {
  const ref = Date.parse(str(asOf))
  const at = Date.parse(str(lane.lastActive))
  return Number.isFinite(ref) && Number.isFinite(at) ? Math.max(0, (ref - at) / 1000) : null
}

/**
 * The lanes the filter row keeps: each column's filter '' (All) or matching,
 * the Event log's rule (utils/column-sheet.mjs sheetRowMatches). Updated
 * picks the write's age, Last active the age of the last token minute
 * against the answer's `asOf` (a lane with none matches no age).
 * @template T
 * @param {T[]} lanes
 * @param {Record<string, string>} f
 * @param {string} [asOf]
 * @returns {T[]}
 */
export function filterLanes(lanes, f, asOf = '') {
  if (!lanesFiltered(f)) return lanes.slice()
  const cells = {
    textOf: laneText,
    choiceOf: laneChoice,
    custom: (l, col, q) => {
      if (col === 'state' && q === 'live') return laneOpen(l) && laneState(l) !== LANE_STATE_NO_REPORT /* 3.4: live keeps the paused lanes too */
      if (col === 'state' && q === LANE_STATE_DEFAULT) return laneOpen(l) || laneState(l) === 'no_window'
      if (col === 'updated') return ageMatches(l, q)
      if (col !== 'active') return undefined
      const s = activeSeconds(l, asOf)
      return s !== null && ageMatches({ ageS: s }, q)
    },
  }
  return lanes.filter((l) => sheetRowMatches(l, f, LANE_SHEET_COLUMNS, cells))
}

/** True when any filter is set. */
export function lanesFiltered(f) {
  return sheetFiltersActive(f, LANE_SHEET_COLUMNS)
}

/** The distinct non-empty values, sorted as words with numbers. */
export function uniqSorted(vals) {
  return [...new Set(vals.filter(Boolean))].sort((a, b) => a.localeCompare(b, undefined, { numeric: true }))
}

/**
 * The Workspace select's choices: the workspaces in the answer plus every
 * workspace of the viewer (`viewer`, the session's memberships, the list the
 * top-left switcher shows; owner HUM-10, t1 593d3c3c msg 4d0cb15d, SPL-8706),
 * each once by id (case ignored; a lane's spelling wins, the filter matches
 * it), shown by name (else the id), sorted by name (SPL-4705). A workspace
 * with no lane is offered and filters to an empty sheet.
 * @param {{ workspace?: string, workspaceName?: string }[]} lanes
 * @param {{ id?: string, name?: string, label?: string }[]} [viewer]
 */
function laneWorkspaceChoices(lanes, viewer = []) {
  const byKey = new Map()
  for (const l of lanes) {
    const k = String(l.workspace || '').toLowerCase()
    if (k && !byKey.has(k)) byKey.set(k, { id: l.workspace, name: l.workspaceName || l.workspace })
  }
  for (const w of Array.isArray(viewer) ? viewer : []) {
    const id = w && typeof w.id === 'string' ? w.id.trim() : ''
    const k = id.toLowerCase()
    if (!k) continue
    const name = (typeof w.name === 'string' && w.name.trim()) || (typeof w.label === 'string' && w.label.trim()) || ''
    const hit = byKey.get(k)
    if (!hit) byKey.set(k, { id, name: name || id })
    else if (name && hit.name === hit.id) hit.name = name
  }
  return [...byKey.values()].sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }))
}

/**
 * Each select's choices: the distinct non-empty values in the answer, sorted
 * (prio 1 first); the Workspace select adds every workspace of the viewer.
 * @param {object[]} lanes
 * @param {{ id?: string, name?: string, label?: string }[]} [viewerWorkspaces]
 */
export function laneFilterChoices(lanes, viewerWorkspaces = []) {
  const uniq = uniqSorted
  return { box: uniq(lanes.map((l) => l.box)), priority: uniq(lanes.map((l) => (l.priority ? String(l.priority) : ''))),
    vendor: uniq(lanes.map((l) => l.vendor)), state: uniq(lanes.map(laneState)), workspace: laneWorkspaceChoices(lanes, viewerWorkspaces) }
}

/**
 * The poll's rule (C18): fetch when visible and nothing is in hand yet or a
 * full LANES_POLL_MS has passed since the last fetch; never while hidden,
 * never after a 403.
 * @param {{ visibilityState: string, lastAt: number, now: number, forbidden?: boolean }} s
 */
export function lanesShouldFetch({ visibilityState, lastAt, now, forbidden = false }) {
  if (forbidden || visibilityState !== 'visible') return false
  return !lastAt || now - lastAt >= LANES_POLL_MS
}

/**
 * The page's poll (C18): a fetch at once, then one per LANES_POLL_MS while
 * the browser tab is visible. A fetch out of turn (a tab shown again after a
 * missed tick: `wake`; the Refresh button: `refresh`) restarts the minute,
 * so the next one is a full minute later, never sooner and never later. The
 * clock and the timer are injectable for the unit test.
 * @param {{ load: () => unknown, visibility: () => string, forbidden?: () => boolean,
 *   now?: () => number, setTimer?: (fn: () => void, ms: number) => unknown, clearTimer?: (h: unknown) => void }} o
 */
export function startLanesPoll(o) {
  const now = o.now || (() => Date.now())
  const setTimer = o.setTimer || ((fn, ms) => setInterval(fn, ms))
  const clearTimer = o.clearTimer || ((h) => clearInterval(/** @type {any} */ (h)))
  const forbidden = o.forbidden || (() => false)
  let lastAt = 0
  let handle = null
  const fetchNow = () => { lastAt = now(); o.load() }
  const restart = () => {
    if (handle !== null) clearTimer(handle)
    handle = setTimer(tick, LANES_POLL_MS)
  }
  function tick() {
    if (lanesShouldFetch({ visibilityState: o.visibility(), lastAt, now: now(), forbidden: forbidden() })) fetchNow()
  }
  tick()
  restart()
  return {
    wake: () => {
      if (!lanesShouldFetch({ visibilityState: o.visibility(), lastAt, now: now(), forbidden: forbidden() })) return
      fetchNow()
      restart()
    },
    refresh: () => { fetchNow(); restart() },
    stop: () => { if (handle !== null) clearTimer(handle); handle = null },
  }
}

/* ---- the agent card's Lanes tab (spec 153 3.9, SPL-4206; owner HUM-10, t1
   fb9b6e4b, msgs 78f2071b and 470ae116): the lanes an agent works on, each
   linking to its row on Monitoring -> Lanes (?lane=<id@box>). The hub's lane
   row carries no spawner or owner field, so a role seat lists only its own
   lane rows, never the lanes it placed. */

/** The query key of the Lanes page's deep link: the lane it selects and scrolls to. */
export const LANE_QUERY = 'lane'

/**
 * An agent's own lanes, in the order given: the same id, and the same box
 * when both name one (an id runs on more than one box).
 * @template {{ agentId: string, box: string }} T
 * @param {T[]} lanes
 * @param {string} agentId
 * @param {string} box
 * @returns {T[]}
 */
export function agentLanes(lanes, agentId, box) {
  return lanes.filter((l) => l.agentId === agentId && (!l.box || !box || l.box === box))
}

/** The link to a lane's row on Monitoring -> Lanes. */
export function laneDeepLink(lane) {
  return { path: '/monitoring/lanes', query: { [LANE_QUERY]: laneName(lane) } }
}

/**
 * One read of the lanes: the fleet route for an operator admin, else (after
 * its 403, remembered in `s.own`) the workspace's own, as the Lanes page.
 * `ended` is the fleet route's ended window in hours (3.32; undefined = the
 * hub's default); the workspace route sends no ended lane.
 * @param {{ getFleetLanes: (own?: boolean, ended?: string) => Promise<unknown> }} api
 * @param {{ own: boolean, operatorVisible: boolean }} s
 * @param {string} [ended]
 */
export async function readLanes(api, s, ended) {
  if (s.own && !s.operatorVisible) return api.getFleetLanes(true)
  try {
    return await api.getFleetLanes(false, ended)
  } catch (e) {
    if (/** @type {{ status?: number }} */ (e)?.status !== 403 || s.operatorVisible) throw e
    s.own = true
    return api.getFleetLanes(true)
  }
}

function mockStore() {
  try { return typeof localStorage === 'undefined' ? null : localStorage } catch { return null }
}

/** The mock's discussion: a topic of the mock workspace (a full uuid). */
export const LANES_MOCK_TOPIC = '5e7b15c9-2995-427d-8b05-659762fbb9d8'

/** The mock discussion's title. */
const LANES_MOCK_TOPIC_TITLE = 'Monitoring: the tab row beside the heading, and a live Lanes tab'

/** The mock workspace's name, the rows' last column (3.8). */
const LANES_MOCK_WORKSPACE = 'Mock workspace'

/**
 * The mock's GET: 403 operator.workspaces unless the e2e opted into the
 * operator admin, else three active lanes as the hub answers them: one on a
 * topic of this workspace with two issues, one on another workspace's topic
 * (no title, its own key only), one with no topic, no issue and no burn.
 * Each row names its workspace (3.8).
 */
export function mockFleetLanes(store = mockStore(), now = new Date(), prios = {}, ended = LANES_ENDED_DEFAULT, pauses = {}) {
  const get = (k) => { try { return store ? store.getItem(k) : null } catch { return null } }
  if (get(LANES_MOCK_OPERATOR_KEY) !== '1') throw mockRefused('/v1/operator/fleet-lanes', mockForbidden())
  const asOf = new Date(Math.floor(now.getTime() / 1000) * 1000)
  const ago = (s) => isoSeconds(new Date(asOf.getTime() - s * 1000))
  const out = { as_of: isoSeconds(asOf), fleet: 'main', lanes: /** @type {any[]} */ ([]) }
  if (get(LANES_MOCK_KEY) === 'empty') return out
  out.lanes = [
    { agent_id: 'c-085', agent_box: 'box-a', vendor: 'claude', scope: 'Spec 153 build row B4: the Lanes tab of Monitoring, its page, its poll and its locale keys',
      topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring',
      issues: [{ key: 'SPL-3075', status: 'wip', priority: 2 }, { key: 'SPL-3215', status: 'wip', priority: 3 }], priority: 2, origin_issue: { key: 'SPL-3158', status: 'done' }, updated_at: ago(240), age_s: 240, last_active: ago(60),
      workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE },
    { agent_id: 'a-277', agent_box: 'box-b', vendor: 'agy', scope: 'Review the locale text',
      topic_id: '0b0c0d0e-1111-4222-8333-444455556666', topic_title: '',
      issues: [{ key: 'SPL-3216', status: '' }], origin_issue: { key: 'OPS-7', status: '' }, updated_at: ago(1500), age_s: 1500, last_active: '',
      workspace: 'w2', workspace_name: 'Other workspace' },
    { agent_id: 'm-039', agent_box: 'box-b', vendor: 'mistral', scope: '', topic_id: '', topic_title: '',
      issues: [], updated_at: ago(3000), age_s: 3000, last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE },
  ]
  if (get(LANES_MOCK_KEY) === 'links') {
    out.lanes.push(
      { agent_id: 'c-791', agent_box: 'box-a', vendor: 'claude', scope: 'Lane ids as links', topic_id: 'dispatch-' + LANES_MOCK_TOPIC.slice(0, 8), topic_title: '',
        issues: [{ key: 'SPL-4791', status: 'wip', priority: 2 }, { key: 'DVN-3', status: '' }], priority: 2, updated_at: ago(3300), age_s: 3300, last_active: '',
        workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE },
      { agent_id: 'c-792', agent_box: 'box-a', vendor: 'claude', scope: 'An old row', topic_id: LANE_UNKNOWN, topic_title: '',
        issues: [{ key: LANE_UNKNOWN, status: '' }], updated_at: ago(3400), age_s: 3400, last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE })
  }
  /* 3.25 (SPL-5235, W1): a lane with four issue keys, its phone card still three lines */
  if (get(LANES_MOCK_KEY) === 'keys') {
    out.lanes.push({ agent_id: 'c-404', agent_box: 'box-a', vendor: 'claude', scope: 'A lane with four issue keys',
      topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring',
      issues: [{ key: 'SPL-4041', status: 'wip', priority: 2 }, { key: 'SPL-4042', status: 'wip' }, { key: 'SPL-4043', status: '' }, { key: 'SPL-4044', status: '' }],
      priority: 2, origin_issue: { key: 'SPL-4040', status: 'done' }, updated_at: ago(900), age_s: 900, last_active: ago(120),
      workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE })
  }
  const mode = get(LANES_MOCK_KEY)
  /* 3.36 (SPL-6996): twelve keys, the Issues column's 30vw cap */
  if (mode === 'many_keys') {
    out.lanes.push({ agent_id: 'c-412', agent_box: 'box-a', vendor: 'claude', scope: 'A lane with twelve issue keys',
      topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring',
      issues: Array.from({ length: 12 }, (_, i) => ({ key: 'SPL-' + (4120 + i), status: i < 3 ? 'wip' : '' })),
      priority: 2, updated_at: ago(800), age_s: 800, last_active: ago(60),
      workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE })
  }
  if (mode === 'topics' || mode === 'prio') {
    out.lanes.splice(1, 0, { agent_id: 'c-733', agent_box: 'box-a', vendor: 'claude', scope: 'Monitoring -> Topics',
      topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring',
      issues: [{ key: 'SPL-3215', status: 'wip', priority: 3 }, { key: 'SPL-4421', status: 'eval', priority: 1 }], priority: 1, updated_at: ago(600), age_s: 600, last_active: '',
      workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE })
  }
  /* 3.14 addendum (owner t1 af921177, msg 62051f1a): the hub sends every
     row a prio and its source; the rows with no live issue prio send 3 */
  if (mode === 'prio') {
    for (const l of out.lanes) Object.assign(l, l.priority ? { priority_source: 'issue' } : { priority: 3, priority_source: 'owner_default' })
  }
  if (mode === 'queue' || mode === 'queueask') out.lanes.push(...mockQueuedRows(ago, prios, mode === 'queueask'))
  if (mode === 'pipeline') out.lanes.push(...mockEndedRows(ago, Number(ended)))
  if (mode === 'liveprio') out.lanes = mockLivePrioRows(ago, prios)
  if (mode === 'windows') out.lanes.push(...mockWindowRows(ago))
  if (mode === 'silent') Object.assign(out, { lanes: [...out.lanes, ...mockSilentRows(ago)], boxes: [{ box: 'box-a', reported_at: ago(1200), fresh: false }, { box: 'box-b', reported_at: ago(60), fresh: true }] })
  /* spec 179 3.4: the hub stores paused on an open lane of a paused discussion */
  for (const l of out.lanes) if (l.state === 'live' && l.discussion && pauses && pauses[l.discussion]) l.state = 'paused'
  return out
}

/**
 * 3.34 (SPL-6994): the liveprio mode's live rows as the hub sends them,
 * newest write first: two on the mock topic the admin may set (their
 * SPL-6994 at the topic's prio from `prios`, else 3, as the hub's PUT
 * follows it; the second also holds SPL-4421 at 1), a role seat and a lane
 * with no topic, both read only.
 * @param {(s: number) => string} ago
 * @param {Record<string, number>} prios
 */
function mockLivePrioRows(ago, prios) {
  const set = Number(prios && prios[LANES_MOCK_TOPIC])
  const p = set >= 1 && set <= 5 ? set : 3
  const own = { key: 'SPL-6994', status: 'wip', priority: p }
  const row = (o) => ({ agent_box: 'box-a', vendor: 'claude', state: 'live', topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE,
    topic_channel: 'monitoring', discussion: LANES_MOCK_TOPIC, last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE, ...o })
  const none = { topic_id: '', topic_title: '', topic_channel: '', discussion: '', issues: [] }
  return [
    row({ agent_id: 'c-492', scope: 'Lanes: a live row\'s prio is a control', issues: [own], priority: p, priority_source: 'issue', prio_set: true, updated_at: ago(300), age_s: 300 }),
    row({ agent_id: 'c-493', scope: 'A lane another issue holds at 1', issues: [own, { key: 'SPL-4421', status: 'eval', priority: 1 }], priority: 1,
      priority_source: 'issue', prio_set: true, updated_at: ago(600), age_s: 600 }),
    row({ agent_id: 'c-001', scope: 'orchestrator', ...none, role_seat: true, priority: 1, priority_source: 'role', prio_lock: 'role_seat', updated_at: ago(900), age_s: 900 }),
    row({ agent_id: 'm-039', agent_box: 'box-b', vendor: 'mistral', scope: '', ...none, priority: 3, priority_source: 'owner_default', prio_lock: 'no_discussion',
      updated_at: ago(3000), age_s: 3000 }),
  ]
}

/**
 * 3.41 (SPL-9611): the windows mode's rows as the hub sends them: a lane
 * whose box reports no window for it, two windows with no lane row, an
 * agent's and a role seat's, then two agents with no id (hub lanes_tmux.go,
 * windowOnlyRow, laneIdlessRows).
 * @param {(s: number) => string} ago
 */
function mockWindowRows(ago) {
  const row = (o) => ({ agent_box: 'box-a', vendor: 'claude', scope: '', topic_id: '', topic_title: '', issues: [], priority: 3, priority_source: 'owner_default',
    updated_at: ago(120), age_s: 120, last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE, ...o })
  return [
    row({ agent_id: 'c-501', state: 'no_window', scope: 'A lane whose agent has quit', topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE,
      issues: [{ key: 'SPL-9611', status: 'wip', priority: 1 }], priority: 1, priority_source: 'issue', updated_at: ago(7200), age_s: 7200 }),
    row({ agent_id: 'c-502', state: 'live', no_lane_row: true, prio_lock: 'no_discussion' }),
    row({ agent_id: 'c-002', state: 'live', no_lane_row: true, role_seat: true, priority: 1, priority_source: 'role', prio_lock: 'role_seat' }),
    /* 3.41.4 (SPL-9721): two sessions with no agent id, a person's and one with no window */
    row({ agent_id: '', brief: 'ad-hoc', state: 'live', no_lane_row: true, prio_lock: 'no_discussion' }),
    row({ agent_id: '', brief: 'grok', vendor: 'grok', state: 'no_window', no_lane_row: true, prio_lock: 'no_discussion' }),
  ]
}

/**
 * 3.41 (SPL-9611): the silent mode's two more rows of box-a: a live lane whose
 * State and Prio the reader may set, and a paused one.
 * @param {(s: number) => string} ago
 */
function mockSilentRows(ago) {
  const row = (o) => ({ agent_box: 'box-a', vendor: 'claude', topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, discussion: LANES_MOCK_TOPIC, prio_set: true,
    issues: [], priority: 3, priority_source: 'owner_default', updated_at: ago(1800), age_s: 1800, last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE, ...o })
  return [row({ agent_id: 'c-511', state: 'live', scope: 'A lane of a box that is off' }), row({ agent_id: 'c-512', state: 'paused', scope: 'A paused lane of that box' })]
}

/** The queue mode's other workspace's topic (a uuid the mock workspace does not hold). */
const LANES_MOCK_FAR_TOPIC = '0b0c0d0e-1111-4222-8333-444455556666'
/** The queue mode's ask on that topic. */
const LANES_MOCK_FAR_ASK = '6a1e0c55-0000-4000-8000-000000000002'

/**
 * 3.31 (SPL-6817): the queue mode's three queued asks as the hub sends them,
 * numbered as askPositions numbers them (the effective prio, then the
 * longest wait): one on the mock topic the admin may set (its discussion's
 * prio from `prios`, the mock's set priorities, else the default 3), one on
 * another workspace's topic at 2, one with no discussion at its own 1.
 * `viaAsk` (the queueask mode, SPL-8677): the other workspace's row is open
 * to the admin through its ask (prio_via ask), at its own priority once set.
 * @param {(s: number) => string} ago
 * @param {Record<string, number>} prios
 * @param {boolean} [viaAsk]
 */
function mockQueuedRows(ago, prios, viaAsk = false) {
  const set = Number(prios && prios[LANES_MOCK_TOPIC])
  const mine = set >= 1 && set <= 5 ? { priority: set, priority_source: 'discussion' } : { priority: 3, priority_source: 'default' }
  const farOwn = Number(prios && prios['ask:' + LANES_MOCK_FAR_ASK])
  const far = !viaAsk ? { priority: 2, priority_source: 'discussion', prio_lock: 'other_workspace' }
    : { ...(farOwn >= 1 && farOwn <= 5 ? { priority: farOwn, priority_source: 'own' } : { priority: 2, priority_source: 'discussion' }), prio_set: true, prio_via: 'ask' }
  const row = (o) => ({ agent_id: '', agent_box: '', state: 'queued', topic_title: '', issues: [], last_active: '', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE, ...o })
  const rows = [
    row({ ask_id: '6a1e0c55-0000-4000-8000-000000000001', brief: 'c003-lanes-queue-position', vendor: 'claude', scope: 'Lanes: queued requests with their position', class: 'feature',
      topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring', discussion: LANES_MOCK_TOPIC,
      issues: [{ key: 'SPL-6817', status: 'wip', priority: 3 }], ...mine, prio_set: true, updated_at: ago(3000), age_s: 3000 }),
    row({ ask_id: LANES_MOCK_FAR_ASK, brief: 'c003-far-locale-review', vendor: 'agy', scope: 'Review the locale text of another workspace', class: 'bug',
      topic_id: LANES_MOCK_FAR_TOPIC, discussion: LANES_MOCK_FAR_TOPIC, ...far,
      workspace: 'w2', workspace_name: 'Other workspace', updated_at: ago(2400), age_s: 2400 }),
    row({ ask_id: '6a1e0c55-0000-4000-8000-000000000003', vendor: 'claude', scope: 'CI: the e2e job reads the generated bundle', class: 'ci',
      topic_id: '', discussion: '', priority: 1, priority_source: 'own', prio_lock: 'no_discussion', updated_at: ago(600), age_s: 600, wait: 'grok weekly limit' }),
  ]
  rows.sort((a, b) => a.priority - b.priority || b.age_s - a.age_s)
  rows.forEach((r, i) => Object.assign(r, { position: i + 1, queue_len: rows.length }))
  return rows
}

/**
 * 3.32 (SPL-6827): the pipeline mode's ended lanes as the hub sends them,
 * after the queue, newest end first, within the window (hours): one whose
 * landed commit is in v5.0.2-c4 (feature), one landed in no release yet
 * (done), one that ended 30 h ago with nothing landed (ended).
 * @param {(s: number) => string} ago
 * @param {number} hours
 */
function mockEndedRows(ago, hours) {
  const row = (o) => ({ agent_box: 'box-a', vendor: 'claude', topic_id: LANES_MOCK_TOPIC, topic_title: LANES_MOCK_TOPIC_TITLE, topic_channel: 'monitoring',
    last_active: '', priority: 3, priority_source: 'owner_default', workspace: 'mock', workspace_name: LANES_MOCK_WORKSPACE, ...o })
  return [
    row({ agent_id: 'c-622', scope: 'Lanes: the queue in one view', state: 'feature', issues: [{ key: 'SPL-6817', status: 'done' }],
      landed_sha: 'a743bb4fbd2d4f37b398d8cd4d122e6e90bf1552', release: 'v5.0.2-c4', updated_at: ago(3600), age_s: 3600 }),
    row({ agent_id: 'c-401', scope: 'Lanes: done and feature', state: 'done', issues: [{ key: 'SPL-6827', status: 'done' }],
      landed_sha: 'b0b1b2b3b4b5b6b7b8b9c0c1c2c3c4c5c6c7c8c9', updated_at: ago(7200), age_s: 7200 }),
    row({ agent_id: 'c-390', scope: 'A lane that landed nothing', state: 'ended', issues: [{ key: 'SPL-6790', status: 'diss' }],
      updated_at: ago(108000), age_s: 108000 }),
  ].filter((l) => l.age_s <= hours * 3600)
}
