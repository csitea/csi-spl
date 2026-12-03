// SPL-5309 (spec 143 costs-allocation.md sections 4, 5, 6; owner HUM-10, t1
// 41a74806, poll 0c5e94b4 answer C, poll 01cbbdea 1B 2B 3B): Reporting ->
// Costs shows each workspace its hand-allocated share of a Persons or Cloud
// item, its row marked with its share and in that label's pie and table
// (the row and the drill SPL-6330 gave it kept); the estate's row of a split
// item names its split, the totals unchanged. The month bodies below are the hub's (GET /v1/tenant/costs),
// read through costMonthOf as the page reads them.
//
// CONTROL: on master before SPL-5309 costMonthOf drops a workspace's
// `human` list and costsLabelRows marks no row allocated and names no
// split, so every Persons, alloc / allocBp and split check here FAILS there.
//
// Run: node --test tests/unit/costs-allocated.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { costsColumnTotals, costsLabelRows as labelRows, costsLabelSlices } from '../../src/utils/costs-labels.mjs'
import { costsBpPct, costsMarkTexts, costsRowMarks, costsSplitText } from '../../src/utils/costs-alloc-marks.mjs'
import * as tc from '../../src/utils/tenant-costs.mjs'
import { costMonthOf, mockTenantCosts } from '../../src/utils/tenant-costs.mjs'
import { COST_ALLOC_MOCK_KEY, mockCostAllocMonth, mockCostAllocPut } from '../../src/utils/cost-allocations.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'

/* the rows as CostsLabel.vue reads them, each with its marks */
const costsLabelRows = (...a) => labelRows(...a).map((r) => ({ ...r, ...costsRowMarks(r) }))

const NOW = new Date(Date.UTC(2026, 10, 11, 10))
const part = (source, pov, kind, usd, extra = {}) => ({ source, project_or_vendor: pov, kind, origin: 'x', usd_micros: usd, eur_micros: usd, units: 0, days: 1, ...extra })
const body = (scope, parts, human = []) => ({ month: '2026-10', scope, parts, human, total: {}, coverage: [] })

function memStore(seed = {}) {
  const m = new Map(Object.entries(seed))
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) }
}

describe('a workspace reads its allocated share', () => {
  const ws = costMonthOf(body('workspace', [
    part('gcp', 'ws-own', 'cloud_run', 10e6),
    part('allocated', 'example-prd', 'Cloud SQL', 324e6, { allocated_source: 'gcp', share_bp: 6000 }),
    part('allocated', 'Hosting invoice', 'cloud', 72e6, { allocated_source: 'cost_entry', share_bp: 4000 }),
  ], [part('allocated', 'Design contractor', 'hr', 1680e6, { allocated_source: 'cost_entry', share_bp: 4000 })]))

  it('Persons: a workspace\'s hr share is kept from the hub\'s human list and is its row, marked 40 %', () => {
    assert.equal(ws.human.length, 1)
    const rows = costsLabelRows('persons', [ws])
    assert.deepEqual(rows.map((r) => [r.key, r.name, r.alloc, r.allocBp, r.allocItem]), [['hr:Design contractor', 'Design contractor', true, 4000, '']])
    assert.equal(rows[0].total.v, 1680e6)
  })

  it('Cloud: an allocated GCP item keeps its project row and drill, marked with its share of that one item', () => {
    const rows = costsLabelRows('cloud', [ws])
    const by = Object.fromEntries(rows.map((r) => [r.key, r]))
    assert.deepEqual(Object.keys(by).sort(), ['entry:Hosting invoice', 'example-prd', 'ws-own'])
    assert.deepEqual([by['example-prd'].alloc, by['example-prd'].allocBp, by['example-prd'].allocItem, by['example-prd'].drill], [true, 6000, 'example-prd · Cloud SQL', 'project'])
    assert.deepEqual([by['entry:Hosting invoice'].alloc, by['entry:Hosting invoice'].allocBp, by['entry:Hosting invoice'].allocItem], [true, 4000, ''])
    assert.deepEqual([by['ws-own'].alloc, by['ws-own'].allocBp], [false, 0], 'the workspace\'s own cost is no share')
    assert.equal(costsLabelSlices(rows).length, 3, 'every row in the pie')
    assert.equal(costsColumnTotals(rows, ['2026-10']).total.v, 406e6)
  })

  it('Total: a summary row holding a share is not marked, nor loads the marks (R7 a-097 W1)', () => {
    const t = (k, v) => k + (v ? ' ' + JSON.stringify(v) : '')
    const rows = labelRows('total', [ws])
    for (const r of rows) {
      assert.equal(r.am, null, r.key + ' keeps no marks parts')
      assert.deepEqual(costsMarkTexts({ ...r, am: r.am || [{ source: 'allocated', share_bp: 6000 }] }, { t, section: 'total', names: {}, display: r.name }), { alloc: '', split: '' })
    }
    assert.equal(labelRows('tokens', [ws]).some((r) => r.am), false)
  })

  it('the project drill: the service row is the item, its share said', () => {
    const [row] = costsLabelRows('cloud', [ws], { project: 'example-prd' })
    assert.deepEqual([row.key, row.alloc, row.allocBp], ['Cloud SQL', true, 6000])
  })

  it('a project row of several split services says "a share of" it, no single percentage', () => {
    const two = costMonthOf(body('workspace', [
      part('allocated', 'example-prd', 'Cloud SQL', 324e6, { allocated_source: 'gcp', share_bp: 6000 }),
      part('allocated', 'example-prd', 'Cloud Run', 187.5e6, { allocated_source: 'gcp', share_bp: 6000 }),
    ]))
    const [row] = costsLabelRows('cloud', [two])
    assert.deepEqual([row.key, row.alloc, row.allocBp, row.allocItem], ['example-prd', true, 0, ''])
  })

  it('a share that differs month to month (a person split) is marked without a percentage', () => {
    const m = (bp) => costMonthOf(body('workspace', [], [part('allocated', 'Payroll', 'hr', 5e6, { allocated_source: 'cost_entry', share_bp: bp, group: 'salary' })]))
    const [row] = costsLabelRows('persons', [m(7000), m(3000)])
    assert.equal(row.alloc, true)
    assert.equal(row.allocBp, 0)
    assert.equal(row.group, 'salary')
  })
})

describe('the estate names a split, its amounts whole', () => {
  const split = [{ workspace_id: 'acme', share_bp: 6000 }, { workspace_id: 'globex', share_bp: 4000 }]
  const est = (withSplit) => costMonthOf(body('estate', [
    part('gcp', 'example-prd', 'Cloud SQL', 540e6, withSplit ? { allocation: split } : {}),
    part('gcp', 'example-prd', 'Cloud Run', 312.5e6),
    part('cost_entry', 'Hosting invoice', 'cloud', 180e6, withSplit ? { allocation: split } : {}),
  ]))

  it('a project row whose services are split apart says "in part"; a whole item names its shares', () => {
    const rows = costsLabelRows('cloud', [est(true)])
    const by = Object.fromEntries(rows.map((r) => [r.key, r]))
    assert.equal(by['example-prd'].split, 'part')
    assert.deepEqual(by['entry:Hosting invoice'].split, [{ workspaceId: 'acme', bp: 6000 }, { workspaceId: 'globex', bp: 4000 }])
    const svc = Object.fromEntries(costsLabelRows('cloud', [est(true)], { project: 'example-prd' }).map((r) => [r.key, r]))
    assert.deepEqual(svc['Cloud SQL'].split.map((s) => s.bp), [6000, 4000])
    assert.equal(svc['Cloud Run'].split, null)
  })

  it('the totals do not change with a split', () => {
    const tot = (m) => costsColumnTotals(costsLabelRows('cloud', [m]), ['2026-10']).total.v
    assert.equal(tot(est(true)), tot(est(false)))
    assert.equal(tot(est(true)), 1032.5e6)
  })

  it('the split reads larger share first, a name where one is known', () => {
    assert.equal(costsSplitText([{ workspaceId: 'globex', bp: 4000 }, { workspaceId: 'acme', bp: 6000 }], { acme: 'Acme' }), 'Acme 60 % · globex 40 %')
    assert.deepEqual([10000, 3333, 3330, 1].map(costsBpPct), ['100', '33.33', '33.3', '0.01'])
  })

  it('the marks in words: the key and its values, the split only on Persons and Cloud', () => {
    const t = (k, v) => k + (v ? ' ' + JSON.stringify(v) : '')
    const [row] = labelRows('cloud', [est(true)]).filter((r) => r.key === 'entry:Hosting invoice')
    const ctx = { t, names: { acme: 'Acme' }, display: 'Hosting invoice' }
    assert.deepEqual(costsMarkTexts(row, { ...ctx, section: 'cloud' }), { alloc: '', split: 'reporting.costs.split {"split":"Acme 60 % · globex 40 %"}' })
    assert.deepEqual(costsMarkTexts(row, { ...ctx, section: 'total' }), { alloc: '', split: '' })
    const [mine] = labelRows('persons', [costMonthOf(body('workspace', [], [part('allocated', 'Payroll', 'hr', 5e6, { allocated_source: 'cost_entry', share_bp: 4000 })]))])
    assert.equal(costsMarkTexts(mine, { ...ctx, section: 'persons', display: 'Payroll' }).alloc, 'reporting.costs.allocated_of {"pct":"40","item":"Payroll"}')
  })
})

describe('the mock: a split saved in Settings shows on both Costs pages', () => {
  const store = memStore({ [TOKENS_MOCK_OPERATOR_KEY]: '1' })
  const alloc = (sc, m, now, cur) => mockCostAllocMonth(tc, sc, { month: m, now, currency: cur }, store)
  const read = (sc) => costMonthOf(mockTenantCosts('2026-10', { now: NOW, scenario: sc, alloc }))
  const cloudTotal = (m) => costsColumnTotals(costsLabelRows('cloud', [m]), ['2026-10']).total.v
  const before = cloudTotal(read('alloc'))

  it('before a split: the estate rows name none, a workspace has no share', () => {
    assert.ok(costsLabelRows('cloud', [read('alloc')]).every((r) => r.split === null))
    assert.equal(costsLabelRows('cloud', [read('alloc:acme')]).length, 0)
  })

  it('60/40 on example-prd Cloud SQL: Acme reads 60 % of it, Globex 40 %, the estate total the same', () => {
    mockCostAllocPut({ source: 'gcp', project_or_vendor: 'example-prd', kind: 'Cloud SQL', shares: [{ workspace_id: 'acme', share_bp: 6000 }, { workspace_id: 'globex', share_bp: 4000 }] }, store)
    const acme = costsLabelRows('cloud', [read('alloc:acme')])
    assert.deepEqual(acme.map((r) => [r.key, r.allocBp, r.total.v]), [['example-prd', 6000, 324e6]])
    assert.equal(costsLabelRows('cloud', [read('alloc:globex')])[0].total.v, 216e6)
    assert.equal(cloudTotal(read('alloc')), before)
    const svc = costsLabelRows('cloud', [read('alloc')], { project: 'example-prd' }).find((r) => r.key === 'Cloud SQL')
    assert.equal(costsSplitText(svc.split, { acme: 'Acme', globex: 'Globex' }), 'Acme 60 % · Globex 40 %')
    assert.ok(JSON.parse(store.getItem(COST_ALLOC_MOCK_KEY)).length === 1)
  })

  it('floor rounding: shares of 3333, 3333 and 3334 bp never sum past the item (the hub\'s rule)', () => {
    mockCostAllocPut({ source: 'cost_entry', project_or_vendor: 'Support desk', kind: 'hr', shares: [{ workspace_id: 't1', share_bp: 3333 }, { workspace_id: 'acme', share_bp: 3333 }, { workspace_id: 'globex', share_bp: 3334 }] }, store)
    const sum = ['t1', 'acme', 'globex'].reduce((s, w) => s + read('alloc:' + w).human.reduce((n, p) => n + p.usdMicros, 0), 0)
    assert.ok(sum <= 2600e6 && sum > 2600e6 - 3, String(sum))
    assert.equal(costsLabelRows('persons', [read('alloc:acme')])[0].allocBp, 3333)
  })
})
