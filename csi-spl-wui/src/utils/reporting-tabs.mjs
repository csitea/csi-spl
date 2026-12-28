// csi-spl-wui/src/utils/reporting-tabs.mjs
//
// spec 143 1.2 (SPL-2324, SPL-2351): the Reporting section's tabs, one list
// for the tab bar (pages/reporting.vue) and the tests, built like
// monitoring-tabs.mjs. Each tab is its own path, /reporting/<id>, so each is
// its own chunk loaded on demand and the back button walks through them.
// Releases comes first and is where /reporting lands.

import { productPath } from './signed-out-redirect.mjs'

/** The tabs in their order. `ready: false` reserves an id and its path for a
 *  tab whose page does not exist yet: the bar never draws it. The lane that
 *  lands a tab's page flips its `ready`. */
export const REPORTING_TABS = Object.freeze([
  /* spec 143 2: every signed-in member (its page is spec 143 row 3; the
     shell holds a placeholder there) */
  Object.freeze({ id: 'releases', path: '/reporting/releases', labelKey: 'reporting.tab.releases', adminOnly: false, operatorsOnly: false, ready: true }),
  /* spec 143 3 (T033, SPL-2789; SPL-9870, owner HUM-10, msg b9cf9781): the
     workspace's owner and its admins (`staff`); an operator admin too, also
     while /v1/view/me has not answered (`operatorToo`) */
  Object.freeze({ id: 'sql', path: '/reporting/sql', labelKey: 'reporting.tab.sql', adminOnly: false, operatorsOnly: false, staff: true, operatorToo: true, ready: true }),
  /* spec 143 costs-redesign.md 3.2, slice S1 (SPL-3798, owner HUM-10, t1
     1be0e370, msg 3f1c7128, answer 6 A): Costs replaces the reserved Tokens
     tab, four pages under /reporting/costs (utils/reporting-costs.mjs), for
     a member holding costs.read (biz_owner, admin) */
  Object.freeze({ id: 'costs', path: '/reporting/costs', labelKey: 'reporting.tab.costs', adminOnly: false, operatorsOnly: false, perm: 'costs.read', ready: true }),
  /* spec 163 G5, row B1 (SPL-4250; owner HUM-10, poll 337fb605, msg
     449350b3, Q8 B): the workspace's owner and its admins only (`staff`,
     the hub's TenantOwner || Has(rbac.Admin) on GET /v1/reporting/marketing) */
  Object.freeze({ id: 'marketing', path: '/reporting/marketing', labelKey: 'reporting.tab.marketing', adminOnly: false, operatorsOnly: false, staff: true, ready: true }),
  /* SPL-4697 (spec 143 incomes.md 3; owner HUM-10, csitea 450418ab, msg
     e793f8d0): the workspace's OWNER only (`owner`, the hub's TenantOwner on
     GET /v1/reporting/incomes); an admin does not see it */
  Object.freeze({ id: 'incomes', path: '/reporting/incomes', labelKey: 'reporting.tab.incomes', adminOnly: false, operatorsOnly: false, owner: true, ready: true }),
  /* spec 125 B7 (SPL-4741, case C-NVS-7; owner HUM-10, topic fc0119cd, C7
     as rewritten, SPL-4792, msg cfa78746): every person of the Netvisor
     workspace, never a role: drawn once the reader's forecast read answered
     2xx (`who.netvisorReader`, utils/reporting-finance.mjs
     netvisorReaderProbe) */
  Object.freeze({ id: 'finance', path: '/reporting/finance', labelKey: 'reporting.tab.finance', adminOnly: false, operatorsOnly: false, netvisorReader: true, ready: true }),
  Object.freeze({ id: 'issues', path: '/reporting/issues', labelKey: 'reporting.tab.issues', adminOnly: false, operatorsOnly: false, ready: false }),
  Object.freeze({ id: 'posts', path: '/reporting/posts', labelKey: 'reporting.tab.posts', adminOnly: false, operatorsOnly: false, ready: false }),
  /* spec 143 tasks T053: the fleet's lanes, operator admins only */
  Object.freeze({ id: 'lanes', path: '/reporting/lanes', labelKey: 'reporting.tab.lanes', adminOnly: false, operatorsOnly: true, ready: false }),
])

/** Where /reporting itself goes. */
export const REPORTING_DEFAULT_PATH = REPORTING_TABS[0].path

/**
 * The tabs the bar draws for this reader: the ready ones; an admin-only one
 * for a workspace admin (an operator admin is one); an operator-only one for
 * an admin of the operator workspace only (`who.operator`), never for a
 * workspace admin as such; a `staff` one for the workspace's owner or an
 * admin (`who.staff`, monitoring-tabs.mjs monitoringStaff), with
 * `operatorToo` for `who.operator` as well; an `owner` one
 * for the workspace's owner only (`who.owner`, read-gates.mjs
 * reportingOwner); a tab naming a `perm` only when `who.can` grants it; a
 * `netvisorReader` one only when `who.netvisorReader` (the hub answered the
 * reader's Netvisor forecast read). Not known yet = hidden; the hub's 403 is
 * the control.
 * @param {{ admin?: boolean, operator?: boolean, staff?: boolean, owner?: boolean, netvisorReader?: boolean, can?: (perm: string) => boolean }} [who]
 */
export function visibleReportingTabs(who = {}) {
  return REPORTING_TABS.filter((tab) => reportingTabShows(tab, who))
}

/**
 * visibleReportingTabs' rule for one tab (the tests run it on a reserved tab
 * with `ready` forced on).
 * @param {{ ready: boolean, adminOnly?: boolean, operatorsOnly?: boolean, staff?: boolean, operatorToo?: boolean, owner?: boolean, netvisorReader?: boolean, perm?: string }} tab
 * @param {{ admin?: boolean, operator?: boolean, staff?: boolean, owner?: boolean, netvisorReader?: boolean, can?: (perm: string) => boolean }} who
 */
export function reportingTabShows(tab, who) {
  return tab.ready
    && (!tab.operatorsOnly || who.operator === true)
    && (!tab.adminOnly || who.admin === true || who.operator === true)
    && (!tab.staff || who.staff === true || (tab.operatorToo === true && who.operator === true))
    && (!tab.owner || who.owner === true)
    && (!tab.netvisorReader || who.netvisorReader === true)
    && (!tab.perm || (typeof who.can === 'function' && who.can(tab.perm) === true))
}

/**
 * The tab a route is on, with or without a locale prefix; a page under a tab
 * keeps it. Null off Reporting and on /reporting itself (it redirects).
 * @param {string} path
 * @returns {string | null}
 */
export function reportingTabFor(path) {
  const p = productPath(path)
  for (const tab of REPORTING_TABS) {
    if (p === tab.path || p.startsWith(tab.path + '/')) return tab.id
  }
  return null
}
