// csi-spl-wui/src/utils/monitoring-tabs.mjs
//
// SPL-1991 (owner HUM-10, t1 dbf2f39b, msg 94283d6b: "go", A on Q1-Q4): the
// Monitoring section's tabs, one list for the tab bar (pages/monitoring.vue)
// and the tests. Each tab is its own path, /monitoring/<id>, so each is its
// own chunk loaded on demand and the back button walks through them (D4).
// Spec 153 3.35 (SPL-6995, owner HUM-10, t1 b9e4d0f4, msg 84c89759: "the
// first tab when opening of the monitoring should be the lanes tab"): Lanes
// comes first, and /monitoring lands on the first tab THIS reader sees
// (monitoringLandingPath): Lanes for whoever sees it, Agents for a plain
// member. It supersedes Q1 A (Agents first) for the landing tab only. The
// fleet tabs are for admins of the operator workspace only (Q3 A).
// SPL-2075: each of Agents and Boxes also has its card, /monitoring/agents/<id@box>
// and /monitoring/boxes/<id> (the old /agents and /boxes pages, moved).
// SPL-3250: the Event log is a tab too, /monitoring/events (the old /events page, moved).

import { productPath } from './signed-out-redirect.mjs'
import { BOOT_READ_TIMEOUT_MS } from './fetch-timeouts.mjs'
import { boundedWait } from './i18n-more-boot.mjs'

/** The tabs in their order. `ready: false` reserves an id and its path for a
 *  tab whose page does not exist yet: the bar never draws it. */
export const MONITORING_TABS = Object.freeze([
  /* spec 153 3.35 (SPL-6995): Lanes is the first tab. 3.2 (SPL-3215, row B4): the fleet's active lanes, refreshed every minute; operator admins see
     every lane, a workspace's owners and admins (`staff`) its own lanes (3.6, row B6, SPL-3229);
     `operatorReader` (SPL-5181): also the operator workspace's product owner, read only */
  Object.freeze({ id: 'lanes', path: '/monitoring/lanes', labelKey: 'monitoring.tab.lanes', operatorsOnly: false, staff: true, operatorReader: true, ready: true }),
  Object.freeze({ id: 'agents', path: '/monitoring/agents', labelKey: 'monitoring.tab.agents', operatorsOnly: false, ready: true }),
  Object.freeze({ id: 'boxes', path: '/monitoring/boxes', labelKey: 'monitoring.tab.boxes', operatorsOnly: false, ready: true }),
  /* SPL-3250 (owner HUM-10, t1 463d7692, msgs 24316f72 + ac1c95f9: "the event log section should be come just one tab of the
     monitoring section", "on both mobile and the desktop"): the personal Event log, for everyone, as its rail section was */
  Object.freeze({ id: 'events', path: '/monitoring/events', labelKey: 'monitoring.tab.events', operatorsOnly: false, ready: true }),
  /* SPL-3986 (owner HUM-10, t1 e0fec998, msg ed506f41): no Costs tab; Reporting -> Costs is its one home, and the
     old /monitoring/costs link redirects there (pages/monitoring/costs/index.vue, spec 143 S1, SPL-3798) */
  /* spec 140 4.1 (SPL-2322): the fleet's live token burn per agent type and agent, operator admins only */
  Object.freeze({ id: 'tokens', path: '/monitoring/tokens', labelKey: 'monitoring.tab.tokens', operatorsOnly: true, ready: true }),
  /* spec 153 3.10 (SPL-4421, row B10; owner HUM-10, t1 08213e0e, msg 8caf41ec): the same lanes, one row per topic
     with its lanes and issues; the same readers as Lanes (it reads the same routes) */
  Object.freeze({ id: 'topics', path: '/monitoring/topics', labelKey: 'monitoring.tab.topics', operatorsOnly: false, staff: true, ready: true }),
  /* spec 160 3.5 (SPL-3888, row B5): the box file streams, live; `staffOnly`: the workspace's owner or an admin
     only, no operator bypass (the read routes' gate, 3.4: an operator who is neither gets 403) */
  Object.freeze({ id: 'file-streams', path: '/monitoring/file-streams', labelKey: 'monitoring.tab.file_streams', operatorsOnly: false, staff: true, staffOnly: true, ready: true }),
  /* spec 181 row B13 (gap G14; Q-17 B, Q-18 C): the owner's overdue list, every private workspace's invoice
     unpaid past its due date, and the mark paid on the bank transfer; operator admins only, as Tokens */
  Object.freeze({ id: 'invoices', path: '/monitoring/invoices', labelKey: 'monitoring.tab.invoices', operatorsOnly: true, ready: true }),
])


/**
 * The tabs the bar draws for this reader: the ready ones, the operator-only
 * ones only for an operator, a `staff` one for an operator or a workspace
 * owner or admin (`who.staff`), a `staffOnly` one for `who.staff` alone (an
 * operator who is neither owner nor admin does not see it), a tab naming a `perm` only when `who.can`
 * grants it (no `can` = not known yet: hidden; the hub's 403 is the control);
 * an `operatorReader` tab also for `who.operatorReader` (SPL-5181).
 * @param {{ operator?: boolean, staff?: boolean, operatorReader?: boolean, can?: (perm: string) => boolean }} [who]
 */
export function visibleMonitoringTabs(who = {}) {
  return MONITORING_TABS.filter((tab) => tab.ready && (!tab.operatorsOnly || who.operator === true)
    && (!('staff' in tab) || (!tab.staffOnly && who.operator === true) || who.staff === true || (tab.operatorReader === true && who.operatorReader === true))
    && (!tab.perm || (typeof who.can === 'function' && who.can(tab.perm) === true)))
}

/** The first tab every reader sees, whoever they are (Agents): where a
 *  reader with no rights known lands (Q1 A: no Overview tab). */
export const MONITORING_DEFAULT_PATH = visibleMonitoringTabs()[0].path

/**
 * Spec 153 3.35 (SPL-6995): where /monitoring itself goes for this reader,
 * the first tab the bar draws for them, never one they cannot see.
 * @param {{ operator?: boolean, staff?: boolean, operatorReader?: boolean, can?: (perm: string) => boolean }} [who]
 * @returns {string}
 */
export function monitoringLandingPath(who = {}) {
  return visibleMonitoringTabs(who)[0]?.path ?? MONITORING_DEFAULT_PATH
}

/** SPL-7045: how long bare /monitoring waits on GET /v1/view/me before it
 *  lands as a reader whose me read failed: the boot read budget. */
export const MONITORING_ME_WAIT_MS = BOOT_READ_TIMEOUT_MS

/**
 * SPL-7045 (N2 of SPL-6995): resolves true when the me read settles (answer
 * or failure), false after `ms`, whichever is first, so /monitoring never
 * waits on a read that never answers. The bound is boundedWait's
 * (utils/i18n-more-boot.mjs); `signal` aborting (the page unmounting) clears
 * its timer, and the wait then never resolves. `timers` are injectable for
 * the unit test.
 * @param {Promise<unknown>} read access.load()
 * @param {AbortSignal} [signal]
 * @param {number} [ms]
 * @param {{ set?: typeof setTimeout, clear?: typeof clearTimeout }} [timers]
 * @returns {Promise<boolean>}
 */
export function monitoringMeWait(read, signal, ms = MONITORING_ME_WAIT_MS, { set = setTimeout, clear = clearTimeout } = {}) {
  const never = new Promise(() => {})
  if (signal?.aborted) return never
  let id
  const stop = () => clear(id)
  signal?.addEventListener('abort', stop, { once: true })
  return boundedWait(read, ms, { set: (fn, n) => (id = set(fn, n)), clear }).then((inTime) => {
    signal?.removeEventListener('abort', stop)
    return signal?.aborted ? never : inTime
  })
}

/**
 * Spec 153 3.6 (row B6, SPL-3229): whether the reader is the workspace's
 * owner or an admin, the hub's own pair (`TenantOwner || Has(rbac.Admin)`):
 * tenant_owner, or `admin` anywhere in the role set (the primary role
 * counts too, for a me answer with no `roles`). Not known yet (null): no.
 * @param {{ tenantOwner?: boolean, role?: string | null, roles?: string[] } | null | undefined} me utils/access.mjs normalizeMe
 */
export function monitoringStaff(me) {
  if (!me) return false
  return me.tenantOwner === true || me.role === 'admin' || (Array.isArray(me.roles) && me.roles.includes('admin'))
}

/**
 * The tab a route is on: /monitoring/boxes and /monitoring/boxes/<id> are
 * both Boxes, with or without a locale prefix. Null off Monitoring and on
 * /monitoring itself (it redirects).
 * @param {string} path
 * @returns {string | null}
 */
export function monitoringTabFor(path) {
  const p = productPath(path)
  for (const tab of MONITORING_TABS) {
    if (p === tab.path || p.startsWith(tab.path + '/')) return tab.id
  }
  return null
}

/**
 * SPL-2075 (owner HUM-10, t1 dbf2f39b, msg fd5a2bf4): the Agents and Boxes
 * sections went into Monitoring, SPL-3250 the Event log. An old link (/agents,
 * /agents/<id@box>, /boxes, /boxes/<id>, /events, with or without a locale
 * prefix) answers the matching
 * Monitoring path, no locale prefix (the caller adds it); anything else null.
 * Query (`?r=`) and hash (`#box-people`) are the caller's to keep.
 * @param {string} path
 * @returns {string | null}
 */
export function legacyMonitoringPath(path) {
  const p = productPath(path)
  /* SPL-3250: the Event log section went into Monitoring too; its `#<id>` is the caller's to keep */
  if (p === '/events') return '/monitoring/events'
  const m = p.match(/^\/(agents|boxes)(?:\/([^/]+))?$/)
  if (!m) return null
  return '/monitoring/' + m[1] + (m[2] ? '/' + m[2] : '')
}
