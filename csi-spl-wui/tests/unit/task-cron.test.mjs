// Spec 187 4.2.1 (row S8, SPL-7559): the editor's copy of the hub's cron
// rule (src/utils/task-cron.mjs) against the hub's own cases, ported one to
// one from csi-spl-api internal/taskcron/cron_test.go: the field ranges,
// lists, ranges and steps, 0 and 7 as Sunday, the either-day rule, the
// Helsinki working week across both DST changes, the skipped and the
// repeated minute, 29 February across 2100 and the refusals.
// Run: node tests/unit/task-cron.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { cronNext, cronNextTimes, parseCron } from '../../src/utils/task-cron.mjs'

const utc = (y, mo, d, h, mi) => Date.UTC(y, mo - 1, d, h, mi)
const HEL = 'Europe/Helsinki'
const iso = (ms) => new Date(ms).toISOString()

function wantFires(expr, from, tz, ...want) {
  assert.deepEqual(cronNextTimes(expr, tz, from, want.length).map(iso), want.map(iso), expr)
}

function wantRefused(expr, reason, field) {
  const p = parseCron(expr)
  assert.equal(p.ok, false, expr)
  assert.deepEqual({ reason: p.reason, field: p.field }, { reason, field }, expr)
}

describe('task-cron: the hub cron_test.go cases', () => {
  it('each field range: the bounds parse, one past is refused range naming the field', () => {
    for (const e of ['0 0 1 1 0', '59 23 31 12 7', '0-59 0-23 1-31 1-12 0-7']) assert.equal(parseCron(e).ok, true, e)
    const bad = [['60 * * * *', 'minute'], ['* 24 * * *', 'hour'], ['* * 0 * *', 'day_of_month'], ['* * 32 * *', 'day_of_month'],
      ['* * * 0 *', 'month'], ['* * * 13 *', 'month'], ['* * * * 8', 'day_of_week'], ['5-1 * * * *', 'minute'],
      ['*/0 * * * *', 'minute'], ['0-50/0 * * * *', 'minute'], ['99999 * * * *', 'minute']]
    for (const [e, f] of bad) wantRefused(e, 'range', f)
  })

  it('lists, ranges and steps, read back through next', () => {
    const from = utc(2026, 11, 2, 0, 0)
    wantFires('5,10-12,40-50/5 * * * *', from, '', utc(2026, 11, 2, 0, 5), utc(2026, 11, 2, 0, 10), utc(2026, 11, 2, 0, 11),
      utc(2026, 11, 2, 0, 12), utc(2026, 11, 2, 0, 40), utc(2026, 11, 2, 0, 45), utc(2026, 11, 2, 0, 50), utc(2026, 11, 2, 1, 5))
    wantFires('*/20 */12 * * *', from, '', utc(2026, 11, 2, 0, 20), utc(2026, 11, 2, 0, 40), utc(2026, 11, 2, 12, 0))
    wantFires('0 9 1,15 2-3 *', from, '', utc(2027, 2, 1, 9, 0), utc(2027, 2, 15, 9, 0), utc(2027, 3, 1, 9, 0), utc(2027, 3, 15, 9, 0))
    wantFires('0 0 * * 1-5/2', from, '', utc(2026, 11, 4, 0, 0), utc(2026, 11, 6, 0, 0), utc(2026, 11, 9, 0, 0))
  })

  it('0 and 7 are both Sunday, alone and at the end of a range', () => {
    const from = utc(2026, 11, 4, 0, 0)
    const sun = utc(2026, 11, 8, 12, 0)
    wantFires('0 12 * * 0', from, '', sun)
    wantFires('0 12 * * 7', from, '', sun)
    wantFires('0 12 * * 6-7', from, '', utc(2026, 11, 7, 12, 0), sun)
  })

  it('the either-day rule: both restricted, either day fires', () => {
    const from = utc(2026, 11, 1, 0, 0)
    wantFires('0 0 13 * 5', from, '', utc(2026, 11, 6, 0, 0), utc(2026, 11, 13, 0, 0), utc(2026, 11, 20, 0, 0),
      utc(2026, 11, 27, 0, 0), utc(2026, 12, 4, 0, 0), utc(2026, 12, 11, 0, 0), utc(2026, 12, 13, 0, 0))
    wantFires('0 0 13 * *', from, '', utc(2026, 11, 13, 0, 0), utc(2026, 12, 13, 0, 0))
    wantFires('0 0 * * 5', from, '', utc(2026, 11, 6, 0, 0), utc(2026, 11, 13, 0, 0))
  })

  it('*/30 8-18 * * 1-5 in Europe/Helsinki across both DST changes', () => {
    const expr = '*/30 8-18 * * 1-5'
    wantFires(expr, utc(2027, 3, 26, 16, 0), HEL, utc(2027, 3, 26, 16, 30), utc(2027, 3, 29, 5, 0), utc(2027, 3, 29, 5, 30))
    wantFires(expr, utc(2026, 10, 23, 15, 0), HEL, utc(2026, 10, 23, 15, 30), utc(2026, 10, 26, 6, 0), utc(2026, 10, 26, 6, 30))
    const got = cronNextTimes(expr, HEL, utc(2027, 3, 21, 22, 0), 111)
    const wd = (ms) => new Intl.DateTimeFormat('en-US', { timeZone: HEL, weekday: 'short' }).format(new Date(ms))
    assert.equal(got.length, 111)
    assert.equal(wd(got[109]), 'Fri')
    assert.equal(wd(got[110]), 'Mon')
  })

  it('a skipped minute fires at the gap end once; a repeated one once, at its first occurrence', () => {
    wantFires('30 3 * * *', utc(2027, 3, 27, 12, 0), HEL, utc(2027, 3, 28, 1, 0), utc(2027, 3, 29, 0, 30))
    wantFires('*/30 3 * * *', utc(2027, 3, 27, 12, 0), HEL, utc(2027, 3, 28, 1, 0), utc(2027, 3, 29, 0, 0))
    wantFires('30 3 * * *', utc(2026, 10, 24, 12, 0), HEL, utc(2026, 10, 25, 0, 30), utc(2026, 10, 26, 1, 30))
    wantFires('30 3 * * *', utc(2026, 10, 25, 1, 10), HEL, utc(2026, 10, 26, 1, 30))
  })

  it('an expression that never fires answers no time; 29 February is found across 2100', () => {
    const p = parseCron('0 0 30 2 *')
    assert.equal(p.ok, true)
    assert.equal(cronNext(p.sched, utc(2026, 11, 26, 7, 3), ''), 0)
    assert.deepEqual(cronNextTimes('0 0 30 2 *', HEL, utc(2026, 11, 26, 7, 3)), [])
    wantFires('0 0 29 2 *', utc(2097, 1, 1, 0, 0), '', utc(2104, 2, 29, 0, 0))
  })

  it('MON and @hourly are syntax, 6 or 4 fields are fields', () => {
    const syntax = ['0 0 * * MON', '@hourly', '0 0 * JAN *', '0 0 L * *', '0 0 * * 1#2', '0 0 ? * *', '1/5 * * * *', '1- * * * *',
      '1,,2 * * * *', '0  0 * * *', ' 0 0 * * *', '0 0 * * * ', '-1 * * * *', '1,'.repeat(32) + '1 * * * *']
    const named = new Set(['1/5 * * * *', '1- * * * *', '1,,2 * * * *', '-1 * * * *'])
    for (const e of syntax) wantRefused(e, 'syntax', named.has(e) ? 'minute' : '')
    for (const e of ['0 0 * * * *', '0 0 * *', '', '   ']) wantRefused(e, 'fields', '')
    assert.equal(parseCron('0\t0\t*\t*\t*').ok, true)
  })
})
