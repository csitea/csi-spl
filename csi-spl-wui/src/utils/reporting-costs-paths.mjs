// csi-spl-wui/src/utils/reporting-costs-paths.mjs
//
// SPL-7606 (spec 027, lazy-load study Batch 1 C4): Reporting -> Costs' page
// paths and the old links that land on them, without the period and currency
// code. The phone section strip (utils/section-strip.mjs) is on the first
// screen and needs only the paths; importing them from reporting-costs.mjs
// pulled the rest of that file into every first download. reporting-costs.mjs
// re-exports them, so its other importers keep working. The why of each
// page and redirect: reporting-costs.mjs.

import { productPath } from './signed-out-redirect.mjs'

/** The pages in their order; the first is where /reporting/costs lands.
 *  Spec 123 P05 (SPL-6117; owner HUM-10, t1 e2c0e6b4, msg 3a795cdb, Q-9 A:
 *  "First label and the default ... (five labels, Total second)"): the
 *  project's cost first, then the four labels of SPL-5312.
 *  `operatorsOnly`: drawn for an operator admin only (none since SPL-5312:
 *  a workspace reads its own costs on every label, the hub's scope).
 *  `taxOnly`: drawn for a reader of the tax workspace only (SPL-6438). */
export const COSTS_PAGES = Object.freeze([
  Object.freeze({ id: 'project', path: '/reporting/costs/project', labelKey: 'reporting.costs.label.project', operatorsOnly: false }),
  Object.freeze({ id: 'total', path: '/reporting/costs/total', labelKey: 'reporting.costs.label.total', operatorsOnly: false }),
  Object.freeze({ id: 'persons', path: '/reporting/costs/persons', labelKey: 'reporting.costs.label.persons', operatorsOnly: false }),
  Object.freeze({ id: 'cloud', path: '/reporting/costs/cloud', labelKey: 'reporting.costs.label.cloud', operatorsOnly: false }),
  Object.freeze({ id: 'tokens', path: '/reporting/costs/tokens', labelKey: 'reporting.costs.label.tokens', operatorsOnly: false }),
  Object.freeze({ id: 'taxes', path: '/reporting/costs/taxes', labelKey: 'reporting.costs.label.taxes', operatorsOnly: false, taxOnly: true }),
])

export const COSTS_DEFAULT_PATH = COSTS_PAGES[0].path

/** Section 5 "Links": an old path -> its Costs page, no locale prefix (the
 *  caller adds it and keeps the query, `?month=` included). */
export const COSTS_REDIRECTS = Object.freeze({
  '/monitoring/costs': '/reporting/costs/total',
  '/reporting/tokens': '/reporting/costs/tokens',
  '/reporting/costs': COSTS_DEFAULT_PATH,
  /* SPL-5312: the pages before the four labels land on their label; Price
     per token's figures live in Expenses -> AI costs, linked from Tokens */
  '/reporting/costs/spend': '/reporting/costs/total',
  '/reporting/costs/human': '/reporting/costs/persons',
  '/reporting/costs/price': '/reporting/costs/tokens',
  /* SPL-4382 (spec 143 costs-redesign.md 3.8): the paid items are entered
     under Expenses, Costs only reports them */
  '/reporting/costs/paid': '/expenses/ai',
})

/** The Costs page an old link lands on, with or without a locale prefix or a
 *  trailing slash; anything else null (`/monitoring/tokens` stays: live burn).
 * @param {string} path
 */
export function legacyCostsPath(path) {
  const p = productPath(path).replace(/(.)\/+$/, '$1')
  return Object.prototype.hasOwnProperty.call(COSTS_REDIRECTS, p) ? COSTS_REDIRECTS[p] : null
}
