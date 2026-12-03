// SPL-5309 (spec 143 costs-allocation.md section 5): the marks of a Costs
// row that holds a hand-allocated share ("Allocated: 40 % of <item>") or, on
// the estate, names its split ("Split: Acme 60 % · Globex 40 %"). Read from
// the row's `am` parts (costs-labels.mjs finishRow). CostsLabel.vue loads
// this file only when a row has them, so the costs route stays in its
// budget (spec 027 ci_costs_route_gzip_kb).

/** A workspace's share of an estate item split by hand (hub store.CostSourceAllocated). */
const ALLOCATED_SOURCE = 'allocated'

/**
 * A row's marks: { alloc, allocBp, allocItem, split }; none when it has no `am`.
 * @param {{ name: string, drill?: string, am?: Array<object> | null }} r
 */
export function costsRowMarks(r) {
  const parts = r.am || []
  return { ...allocOf(r, parts), split: splitOf(parts) }
}

/**
 * A row's marks in words, { alloc, split } ('' = none): "Allocated: 40 % of
 * <item>" (or "a share of" it) and its split, only on Persons and Cloud: a
 * Total or Tokens row sums several items (R7 a-097 W1).
 * @param {{ name: string, drill?: string, am?: Array<object> | null }} r
 * @param {{ t: Function, section: string, names: Record<string, string>, display: string }} ctx
 *   `t` the i18n translate, `names` the workspace names by id, `display` the row's shown name
 */
export function costsMarkTexts(r, { t, section, names, display }) {
  if (section !== 'persons' && section !== 'cloud') return { alloc: '', split: '' }
  const k = costsRowMarks(r)
  const item = k.allocItem || display
  const alloc = !k.alloc ? '' : k.allocBp ? t('reporting.costs.allocated_of', { pct: costsBpPct(k.allocBp), item }) : t('reporting.costs.allocated_share', { item })
  const sp = k.split
  const split = !sp ? '' : sp === 'part' ? t('reporting.costs.split_part') : t('reporting.costs.split', { split: costsSplitText(sp, names) })
  return { alloc, split }
}

/*
 * SPL-5309 (costs-allocation.md section 5): a workspace's row that holds its
 * share of an estate item split by hand is marked "Allocated: 40 % of
 * <item>". It keeps its place (a GCP project and its drill, SPL-6330), so
 * the percentage is said only when the row is that one item and nothing
 * else; a row of several items (a project of split services, an hr group)
 * reads "a share of" it. `allocItem` names a single GCP item inside its
 * project's row ("example-prd · Cloud SQL"); '' = the row's own name.
 */
function allocOf(r, parts) {
  const mine = parts.filter((p) => p.source === ALLOCATED_SOURCE)
  if (!mine.length) return { alloc: false, allocBp: 0, allocItem: '' }
  const items = new Set(mine.map((p) => [p.allocatedSource, p.projectOrVendor, p.kind].join('|')))
  const one = items.size === 1 && mine.length === parts.length
  const allocItem = one && r.drill === 'project' ? r.name + ' · ' + mine[0].kind : ''
  return { alloc: true, allocBp: one ? oneOf(mine.map((p) => p.shareBP)) || 0 : 0, allocItem }
}

/* the one value every entry holds, else undefined */
function oneOf(list) {
  return list.length && list.every((v) => v === list[0]) ? list[0] : undefined
}

/*
 * SPL-5309: an estate row's split (each part's `allocation`, the hub's
 * annotation): its shares when every part holds the same split, 'part' when
 * only some do or they differ (a project whose services are split apart),
 * null when none is split. The amounts stay whole: a share is an attribution.
 */
function splitOf(parts) {
  const sigs = parts.map((p) => (p.allocation && p.allocation.length ? JSON.stringify(p.allocation) : ''))
  if (!sigs.some(Boolean)) return null
  const one = oneOf(sigs)
  return one ? JSON.parse(one) : 'part'
}

/**
 * The words of a split, the larger share first: "Acme 60 % · Globex 40 %".
 * `names` maps a workspace id to its name; an id it lacks reads as itself.
 * @param {Array<{ workspaceId: string, bp: number }>} shares
 * @param {Record<string, string>} [names]
 */
export function costsSplitText(shares, names = {}) {
  return [...(shares || [])].sort((a, b) => b.bp - a.bp || a.workspaceId.localeCompare(b.workspaceId))
    .map((s) => (names[s.workspaceId] || s.workspaceId) + ' ' + costsBpPct(s.bp) + ' %').join(' · ')
}

/** Basis points as a percentage: 6000 -> '60', 3333 -> '33.33', 3330 -> '33.3'. */
export function costsBpPct(bp) {
  const n = Number.isInteger(bp) ? bp : 0
  return n % 100 === 0 ? String(n / 100) : (n / 100).toFixed(2).replace(/0$/, '')
}

/**
 * The workspace names a split is written with, by id, from the operator's
 * cost-allocation read; {} when it fails (the ids stand in for the names).
 * @param {object} api the spool client (useSpoolApi)
 * @returns {Promise<Record<string, string>>}
 */
export async function costsSplitNames(api) {
  try {
    const b = await api.fleetPaid('alloc', 'operator', '')
    return Object.fromEntries((b?.workspaces || []).filter((w) => w && w.id).map((w) => [String(w.id), String(w.name || w.id)]))
  } catch {
    return {}
  }
}
