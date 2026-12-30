// Spec 123 section 13.8, row P06 (SPL-9961): the project's cost per month, the
// year to date as one bar per month split in its parts, and the bars' code
// out of the shell (the 155 KB first download).
//
// Run: node --test tests/unit/cost-project.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { costProjectAmount, costProjectBars, costProjectColor, costProjectOf, mockCostProject } from '../../src/utils/cost-project.mjs'
import { costsPeriodMonths } from '../../src/utils/reporting-costs.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const now = new Date('2026-10-12T09:00:00Z')
const read = (period, scenario = '') => costProjectOf(mockCostProject(period, { now, scenario, currency: 'EUR' }))
const months = (scenario) => costsPeriodMonths('ytd', now).map((month) => read({ month }, scenario))
const sum = (list, f) => list.reduce((a, x) => a + (f(x) ?? 0), 0)
const month = (parts, o = {}) => costProjectOf({ month: '2026-01', status: 'ended', parts, total: { partial: false }, ...o })

describe('the month bars', () => {
  it('sum to the year total, each part to its year part, in both currencies', () => {
    for (const scenario of ['', 'human', 'share']) {
      const year = read({ year: '2026' }, scenario)
      for (const cur of ['USD', 'EUR']) {
        const bars = costProjectBars(months(scenario), cur)
        assert.equal(bars.length, 10)
        assert.equal(sum(bars, (b) => b.total), costProjectAmount(year.total, cur, 'EUR'), scenario + cur)
        for (const p of year.parts) assert.equal(sum(bars, (b) => b.segments.find((s) => s.part === p.part)?.v), costProjectAmount(p, cur, 'EUR') ?? 0, p.part)
      }
    }
    /* CONTROL: without one closed month the sum is short */
    assert.notEqual(sum(costProjectBars(months('').slice(1), 'USD'), (b) => b.total), read({ year: '2026' }).total.usd)
  })
  it('the segments touch, the dearest month is 100 wide, the running month is marked', () => {
    const bars = costProjectBars(months('human'), 'USD')
    const ends = bars.map((b) => b.segments.reduce((x, s) => { assert.ok(Math.abs(s.x - x) < 1e-9); return s.x + s.w }, 0))
    assert.ok(Math.abs(Math.max(...ends) - 100) < 1e-9)
    assert.deepEqual(bars.filter((b) => b.soFar).map((b) => b.month), ['2026-10'])
  })
  it('a month with no cost is 0 with no width; a part not known is no segment; none known is null, never 0', () => {
    const [zero, some, none] = costProjectBars([
      month([{ part: 'cloud', usd_micros: 0 }]),
      month([{ part: 'cloud', usd_micros: 5 }, { part: 'human', usd_micros: null }]),
      month([{ part: 'cloud', usd_micros: null }]),
    ], 'USD')
    assert.deepEqual([zero.total, zero.segments[0].w], [0, 0])
    assert.deepEqual([some.total, some.segments.map((s) => s.part)], [5, ['cloud']])
    assert.deepEqual([none.total, none.segments], [null, []])
    assert.equal(costProjectBars([month([{ part: 'cloud', usd_micros: 0 }])], 'USD')[0].segments[0].w, 0, 'all months 0: no NaN')
  })
  it('a credit counts in the sum and has no width', () => {
    const [b] = costProjectBars([month([{ part: 'cloud', usd_micros: -3 }, { part: 'ai_tokens', usd_micros: 10 }])], 'USD')
    assert.deepEqual([b.total, b.segments.map((s) => s.w)], [7, [0, 100]])
  })
  it('each part has its own colour', () => {
    assert.equal(new Set(['cloud', 'owned_hardware', 'ai_tokens', 'human'].map(costProjectColor)).size, 4)
  })
})

describe('the chunk rule (ci_initial_gzip_kb stays <= 155)', () => {
  it('only the project page names the bars, and only with import()', () => {
    const walk = (d) => readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(d, e.name)) : [join(d, e.name)]))
    const src = (f) => readFileSync(f, 'utf8')
    const users = walk(join(WUI, 'src')).filter((f) => /\.(vue|ts|mjs)$/.test(f) && !f.endsWith('CostProjectBars.vue') && /CostProjectBars/.test(src(f)))
    assert.deepEqual(users.map((f) => relative(WUI, f)), ['src/pages/reporting/costs/project.vue'])
    assert.match(src(users[0]), /defineAsyncComponent\(\(\) => import\('~\/components\/reporting\/CostProjectBars\.vue'\)\)/)
    assert.doesNotMatch(src(users[0]), /^import [^\n]*CostProjectBars/m)
  })
})
