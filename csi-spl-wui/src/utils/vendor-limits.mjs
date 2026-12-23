/**
 * The Token limits section of Settings (SPL-9190, spec 192 row L9; owner
 * HUM-10, t1 87d9662d msg 90ee31b5): every agent login of the workspace's
 * boxes, per box, vendor and OS user, for its biz owners and admins
 * (vendor_logins.manage, the AI vendors gate). The hub half is
 * csi-spl-api internal/hub/vendor_limits.go:
 *   GET /v1/vendor-limits   { now, rows: [{ box, kind, os_user, expires_at, weekly_pct,
 *                             weekly_reset, limited, read_at, reported_at, source }] }
 * A row is a login's token expiry, its weekly use and reset, whether it is
 * limited now, and when the box read it. Nothing here holds a token, a key
 * or an email. Node tests import this file; pages/tenant-settings/vendor-limits.vue
 * and the lazy client half (its mock) do too.
 */

/** A row is marked when it expires within this long (the owner's 24 h). */
export const EXPIRES_SOON_MS = 24 * 60 * 60 * 1000

const MIN = 60 * 1000
const HOUR = 60 * MIN
const DAY = 24 * HOUR

import { isoSeconds } from './iso-seconds.mjs'

const str = (v) => (typeof v === 'string' ? v : '')
const arr = (v) => (Array.isArray(v) ? v : [])
const ms = (v) => {
  const n = Date.parse(str(v))
  return Number.isFinite(n) ? n : null
}

function normalizeRow(v) {
  const r = v && typeof v === 'object' ? v : {}
  const pct = Number.isInteger(r.weekly_pct) && r.weekly_pct >= 0 && r.weekly_pct <= 100 ? r.weekly_pct : null
  return {
    box: str(r.box), kind: str(r.kind), osUser: str(r.os_user),
    expiresAt: ms(r.expires_at), weeklyPct: pct, weeklyReset: ms(r.weekly_reset),
    limited: r.limited === true || pct === 100, readAt: ms(r.read_at), source: str(r.source) === 'status' ? 'status' : 'box',
  }
}

/** The soonest of a row's expiry and reset, null when it has neither. */
export function soonestOf(row) {
  const ts = [row.expiresAt, row.weeklyReset].filter((t) => t !== null)
  return ts.length ? Math.min(...ts) : null
}

/** Soonest expiry or reset first, rows with neither last; then box, vendor, user. */
function sortVendorLimits(rows) {
  return [...rows].sort((a, b) => {
    const x = soonestOf(a), y = soonestOf(b)
    if ((x === null) !== (y === null)) return x === null ? 1 : -1
    if (x !== y && x !== null && y !== null) return x - y
    return a.box.localeCompare(b.box) || a.kind.localeCompare(b.kind) || a.osUser.localeCompare(b.osUser)
  })
}

/**
 * GET's answer as the page reads it: rows sorted, times in epoch ms, `now`
 * the hub's clock (the page's own when the hub sent none). Unknown shapes
 * read as no rows.
 */
export function normalizeVendorLimits(raw, localNow = Date.now()) {
  const v = raw && typeof raw === 'object' ? raw : {}
  const now = ms(v.now) ?? localNow
  return { now, rows: sortVendorLimits(arr(v.rows).map(normalizeRow).filter((r) => r.box && r.kind)) }
}

/**
 * A row's marks at `now`: limited (now), expired, expiresSoon (within
 * EXPIRES_SOON_MS), and `alert` when any of them holds.
 */
export function rowMarks(row, now) {
  const expired = row.expiresAt !== null && row.expiresAt <= now
  const expiresSoon = !expired && row.expiresAt !== null && row.expiresAt - now <= EXPIRES_SOON_MS
  return { limited: row.limited, expired, expiresSoon, alert: row.limited || expired || expiresSoon }
}

/**
 * A duration in `locale`, rounded down to the minute, from the browser's own
 * CLDR data (no catalogue key: a unit word translated out of context reads
 * wrong): days and hours from a day, hours and minutes from an hour, else
 * minutes, each unit narrow ("2h 10m", fi "2t 10min", ru "2 ч 10 мин").
 */
export function durationText(locale, span) {
  const a = Math.abs(span)
  const d = Math.floor(a / DAY)
  const h = Math.floor((a % DAY) / HOUR)
  const m = Math.floor((a % HOUR) / MIN)
  const unit = (n, u) => new Intl.NumberFormat(locale, { style: 'unit', unit: u, unitDisplay: 'narrow' }).format(n)
  const parts = d > 0 ? [unit(d, 'day'), unit(h, 'hour')] : h > 0 ? [unit(h, 'hour'), unit(m, 'minute')] : [unit(m, 'minute')]
  return new Intl.ListFormat(locale, { type: 'unit', style: 'narrow' }).format(parts)
}

/**
 * When `at` is from `now`, as text through `t` in `locale`: "2h 10m from
 * now", "3m ago", or "unknown" for no time.
 */
export function relativeTime(t, at, now, locale = 'en') {
  if (at === null || at === undefined) return t('tenant_settings.vendor_limits.unknown')
  const span = durationText(locale, at - now)
  return at >= now ? t('tenant_settings.vendor_limits.in', { span }) : t('tenant_settings.vendor_limits.ago', { span })
}

/** The catalogue key of a failed read: 403 -> forbidden, else load_error. */
export function vendorLimitsErrorKey(e) {
  const status = e && typeof e === 'object' ? /** @type {{ status?: number }} */ (e).status : 0
  return status === 403 ? 'tenant_settings.vendor_limits.forbidden' : 'tenant_settings.vendor_limits.load_error'
}

/** The mock hub's answer (`spool.mock`): three boxes, one limited, one expiring soon, a status row. */
export function mockVendorLimits(now = Date.now()) {
  const at = (d) => isoSeconds(new Date(now + d))
  return {
    now: at(0),
    rows: [
      { box: 'box-a', kind: 'grok', os_user: 'agent', weekly_pct: 100, weekly_reset: at(2 * HOUR + 10 * MIN), limited: true, read_at: at(-3 * MIN), reported_at: at(-2 * MIN), source: 'box' },
      { box: 'box-b', kind: 'claude', os_user: 'agent', expires_at: at(5 * HOUR), weekly_pct: 41, weekly_reset: at(3 * DAY), limited: false, read_at: at(-4 * MIN), reported_at: at(-4 * MIN), source: 'box' },
      { box: 'box-a', kind: 'claude', os_user: 'agent', expires_at: at(2 * DAY), weekly_pct: 12, weekly_reset: at(4 * DAY), limited: false, read_at: at(-1 * MIN), reported_at: at(-1 * MIN), source: 'box' },
      { box: 'box-c', kind: 'agy', os_user: '', expires_at: at(6 * DAY), limited: false, source: 'status' },
    ],
  }
}
