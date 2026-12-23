// SPL-9190, spec 192 row L9: Settings -> Token limits reads the hub's
// /v1/vendor-limits (utils/vendor-limits.mjs): the rows sorted soonest
// expiry or reset first, the marks (limited now, expired, expiring within
// 24 h), the relative times ("2h 10m from now", "3m ago", CLDR units in
// every locale), the error key and the mock hub. The hub half is
// csi-spl-api internal/hub/vendor_limits_test.go; the browser half is
// tests/e2e/vendor-limits.test.mjs.
// RED CONTROLS: sort by box instead of soonestOf -> the order check fails;
// make expiresSoon a 12 h window -> the 20 h row is not marked and the
// marks check fails.
// Run: node tests/unit/vendor-limits.test.mjs
import {
  EXPIRES_SOON_MS,
  durationText,
  mockVendorLimits,
  normalizeVendorLimits,
  relativeTime,
  rowMarks,
  soonestOf,
  vendorLimitsErrorKey,
} from '../../src/utils/vendor-limits.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }

console.log('vendor-limits')
const H = 3600 * 1000
const now = Date.parse('2026-12-23T10:00:00Z')
const at = (d) => new Date(now + d).toISOString()

/* a body as the hub sends it (hub vendorLimitsBody), out of order */
const body = {
  now: at(0),
  rows: [
    { box: 'b2', kind: 'claude', os_user: 'u1', expires_at: at(48 * H), weekly_pct: 12, weekly_reset: at(72 * H), limited: false, read_at: at(-0.05 * H), source: 'box' },
    { box: 'b1', kind: 'none', os_user: 'u1', source: 'box' },
    { box: 'b1', kind: 'grok', os_user: 'u1', weekly_pct: 100, weekly_reset: at(2 * H + 10 * 60000), limited: false, read_at: at(-0.1 * H), source: 'box' },
    { box: 'b3', kind: 'claude', os_user: 'u2', expires_at: at(20 * H), weekly_pct: 101, source: 'box' },
    { box: 'b4', kind: 'agy', os_user: '', expires_at: at(-1 * H), source: 'status' },
    { box: '', kind: 'claude' },
    { box: 'b5', kind: 'claude', os_user: 'u1', token: 'sk-x', email: 'x@example.com', expires_at: 'not a time' },
  ],
}
const v = normalizeVendorLimits(body)
const order = v.rows.map((r) => r.box + '/' + r.kind)
ok('rows: soonest expiry or reset first, rows with neither last, a row with no box dropped', order.join() === 'b4/agy,b1/grok,b3/claude,b2/claude,b1/none,b5/claude', order.join())
ok('the hub clock is now', v.now === now)
ok('no token or email survives the normalise', !JSON.stringify(v).includes('sk-x') && !JSON.stringify(v).includes('example.com'))
const by = Object.fromEntries(v.rows.map((r) => [r.box + '/' + r.kind, r]))
ok('100 % reads limited even when the flag is false', by['b1/grok'].limited === true)
ok('a percent out of 0..100 reads unknown', by['b3/claude'].weeklyPct === null)
ok('soonestOf takes the earlier of expiry and reset', soonestOf(by['b2/claude']) === now + 48 * H)
ok('the status row keeps no user', by['b4/agy'].osUser === '' && by['b4/agy'].source === 'status')

const marks = Object.fromEntries(v.rows.map((r) => [r.box + '/' + r.kind, rowMarks(r, now)]))
ok('marks: limited now', marks['b1/grok'].limited && marks['b1/grok'].alert)
ok('marks: expires within 24 h (20 h)', marks['b3/claude'].expiresSoon && marks['b3/claude'].alert, JSON.stringify(marks['b3/claude']))
ok('marks: expired is not "soon"', marks['b4/agy'].expired && !marks['b4/agy'].expiresSoon && marks['b4/agy'].alert)
ok('marks: 48 h out and 12 % used is not marked', !marks['b2/claude'].alert)
ok('the soon window is 24 h', EXPIRES_SOON_MS === 24 * H)

const t = (k, p = {}) => ({ 'tenant_settings.vendor_limits.in': `${p.span} from now`, 'tenant_settings.vendor_limits.ago': `${p.span} ago`,
  'tenant_settings.vendor_limits.unknown': 'unknown' }[k] ?? k)
ok('relative: "2h 10m from now"', relativeTime(t, now + 2 * H + 10 * 60000 + 59000, now) === '2h 10m from now', relativeTime(t, now + 2 * H + 10 * 60000, now))
ok('relative: days and hours from a day', relativeTime(t, now + 50 * H, now) === '2d 2h from now', relativeTime(t, now + 50 * H, now))
ok('relative: "3m ago"', relativeTime(t, now - 3 * 60000, now) === '3m ago', relativeTime(t, now - 3 * 60000, now))
ok('relative: no time is unknown', relativeTime(t, null, now) === 'unknown')
ok('CLDR units in another locale (fi)', durationText('fi', 2 * H + 10 * 60000) === '2t 10min', durationText('fi', 2 * H + 10 * 60000))

ok('a 403 reads the forbidden line', vendorLimitsErrorKey({ status: 403 }) === 'tenant_settings.vendor_limits.forbidden')
ok('any other failure reads the load error', vendorLimitsErrorKey(new Error('x')) === 'tenant_settings.vendor_limits.load_error')

const m = normalizeVendorLimits(mockVendorLimits(now))
ok('the mock: a limited row first, one expiring soon, a status row', m.rows[0].limited && rowMarks(m.rows[1], now).expiresSoon && m.rows.some((r) => r.source === 'status'))
ok('garbage reads as no rows', normalizeVendorLimits('x').rows.length === 0 && normalizeVendorLimits({ rows: 'x' }).rows.length === 0)

const s = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', s.ok, s.why)

if (failed) {
  console.log(`vendor-limits: ${failed} failure(s)`)
  process.exit(1)
}
console.log('vendor-limits: all passed')
