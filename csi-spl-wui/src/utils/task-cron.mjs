/**
 * Spec 187 4.2.1 (row S8, SPL-7559): the web UI's copy of the hub's cron
 * rule (csi-spl-api internal/taskcron/cron.go), so the editor shows a cron
 * task's next three fire times before the save. No hub route answers them
 * (GET /v1/tasks/preview counts objects only); the hub still parses and
 * walks the expression at the save, so this copy only informs.
 *
 * The grammar: exactly 5 fields, single spaces or tabs, minute 0-59, hour
 * 0-23, day of month 1-31, month 1-12, day of week 0-7 (0 and 7 Sunday);
 * each field `*`, n, a-b, a step on `*` or on a-b, or a comma list of
 * these; at most 64 characters. Both days restricted: either matches. A
 * local minute the clock skips fires at the end of the gap; a repeated one
 * fires once, at its first occurrence. tests/unit/task-cron.test.mjs runs
 * the hub's own cron_test.go cases against this file.
 */

import { isoDateTimeIn } from './date-iso-zone.mjs'

export const CRON_MAX = 64

const FIELDS = [
  { name: 'minute', lo: 0, hi: 59 },
  { name: 'hour', lo: 0, hi: 23 },
  { name: 'day_of_month', lo: 1, hi: 31 },
  { name: 'month', lo: 1, hi: 12 },
  { name: 'day_of_week', lo: 0, hi: 7 },
]

const MIN = 60000
const DAY = 86400000
/* the hub's searchDays: 8 years and a day, so 29 February across 2100 is found */
const SEARCH_DAYS = 8 * 366 + 1

/** A number of a field item, or the refusal reason. */
function cronNumber(s) {
  if (s === '' || !/^[0-9]+$/.test(s)) return { reason: 'syntax' }
  if (s.length > 4) return { reason: 'range' }
  return { n: Number(s) }
}

/** The step after a slash: 1 without one, or the refusal reason. */
function cronStep(item, slash) {
  if (slash < 0) return { n: 1 }
  const s = cronNumber(item.slice(slash + 1))
  if (s.reason) return s
  return s.n < 1 ? { reason: 'range' } : s
}

/** One item of a field: { a, b, step } or the refusal reason. */
function cronItem(item, lo, hi) {
  const slash = item.indexOf('/')
  const base = slash < 0 ? item : item.slice(0, slash)
  const step = cronStep(item, slash)
  if (step.reason) return step
  let a = lo
  let b = hi
  if (base !== '*') {
    const dash = base.indexOf('-')
    if (dash < 0 && slash >= 0) return { reason: 'syntax' }
    const x = cronNumber(dash < 0 ? base : base.slice(0, dash))
    const y = dash < 0 ? x : cronNumber(base.slice(dash + 1))
    if (x.reason || y.reason) return x.reason ? x : y
    a = x.n
    b = y.n
  }
  if (a < lo || b > hi || a > b) return { reason: 'range' }
  return { a, b, step: step.n }
}

/** A field's set of values, or the refusal reason. */
function cronField(text, lo, hi) {
  const set = new Set()
  for (const item of text.split(',')) {
    const r = cronItem(item, lo, hi)
    if (r.reason) return r
    for (let v = r.a; v <= r.b; v += r.step) set.add(v)
  }
  return { set }
}

/**
 * Parses a cron expression as the hub does.
 * @param {unknown} expr
 * @returns {{ ok: true, sched: { sets: Set<number>[], domStar: boolean, dowStar: boolean } } | { ok: false, reason: 'fields' | 'range' | 'syntax', field: string }}
 */
export function parseCron(expr) {
  const e = String(expr ?? '')
  const bad = (reason, field = '') => ({ ok: false, reason, field })
  if (e.length > CRON_MAX) return bad('syntax')
  if (e.trim() === '') return bad('fields')
  const toks = e.split(/[ \t]/)
  if (toks.some((t) => t === '' || /[^0-9*,\-/]/.test(t))) return bad('syntax')
  if (toks.length !== 5) return bad('fields')
  const sets = []
  for (const [i, t] of toks.entries()) {
    const r = cronField(t, FIELDS[i].lo, FIELDS[i].hi)
    if (r.reason) return bad(r.reason, FIELDS[i].name)
    sets.push(r.set)
  }
  if (sets[4].has(7)) { sets[4].delete(7); sets[4].add(0) }
  return { ok: true, sched: { sets, domStar: toks[2] === '*', dowStar: toks[4] === '*' } }
}

function dayMatches(s, dayMs) {
  const d = new Date(dayMs)
  if (!s.sets[3].has(d.getUTCMonth() + 1)) return false
  const dom = s.sets[2].has(d.getUTCDate())
  const dow = s.sets[4].has(d.getUTCDay())
  if (s.domStar && s.dowStar) return true
  if (s.domStar) return dow
  if (s.dowStar) return dom
  return dom || dow
}

/**
 * The zone's offset from UTC at instant t, in ms ('' and 'UTC' are 0), read
 * from the zone's wall clock at that minute (date-iso-zone.mjs, the one lazy
 * file that may call Intl for a picked zone; zones offset by whole minutes).
 */
function offsetAt(tz, t) {
  if (!tz || tz === 'UTC') return 0
  const civil = Date.parse(isoDateTimeIn(t, tz).replace(' ', 'T') + ':00Z')
  return civil - Math.floor(t / MIN) * MIN
}

/** The first minute at which the zone's offset is `off`, between lo and hi. */
function transitionTo(tz, lo, hi, off) {
  let a = Math.floor(lo / MIN)
  let b = Math.ceil(hi / MIN)
  while (a < b) {
    const m = Math.floor((a + b) / 2)
    if (offsetAt(tz, m * MIN) === off) b = m
    else a = m + 1
  }
  return a * MIN
}

/** The instant of local civil minute c (ms, read as UTC) in tz: its first occurrence, or the gap's end. */
function instant(c, tz) {
  const before = offsetAt(tz, c - DAY / 2)
  const after = offsetAt(tz, c + DAY / 2)
  const hits = [c - before, c - after].filter((t) => t + offsetAt(tz, t) === c)
  if (hits.length) return Math.min(...hits)
  return transitionTo(tz, c - after, c - before, after)
}

function nextInDay(s, day, from, ctx) {
  for (let h = Math.floor(from / 60); h < 24; h++) {
    if (!s.sets[1].has(h)) continue
    const m0 = h === Math.floor(from / 60) ? from % 60 : 0
    for (let m = m0; m < 60; m++) {
      if (!s.sets[0].has(m)) continue
      const t = instant(day + (h * 60 + m) * MIN, ctx.tz)
      if (t > ctx.after) return t
    }
  }
  return 0
}

/**
 * The instant (ms) of a local civil time in tz, given as ms read as UTC (a
 * `once` task's date and time in its zone): its first occurrence, or the
 * end of a DST gap.
 * @param {number} civilMs
 * @param {string} [tz]
 */
export function zoneInstant(civilMs, tz = '') {
  return instant(Math.floor(civilMs / MIN) * MIN, tz)
}

/**
 * The local civil time (ms read as UTC) of instant t in tz.
 * @param {number} t
 * @param {string} [tz]
 */
export function zoneCivil(t, tz = '') {
  return t + offsetAt(tz, t)
}

/**
 * The first fire time after `after` (ms), or 0 when none in 8 years.
 * @param {{ sets: Set<number>[], domStar: boolean, dowStar: boolean }} sched parseCron's
 * @param {number} after
 * @param {string} [tz] IANA zone; '' is UTC
 */
export function cronNext(sched, after, tz = '') {
  const local = after + offsetAt(tz, after)
  const start = Math.floor(local / MIN) * MIN + MIN
  let day = Math.floor(start / DAY) * DAY
  const ctx = { tz, after }
  for (let i = 0; i < SEARCH_DAYS; i++, day += DAY) {
    if (!dayMatches(sched, day)) continue
    const from = i === 0 ? Math.floor((start - day) / MIN) : 0
    const t = nextInDay(sched, day, from, ctx)
    if (t) return t
  }
  return 0
}

/**
 * The next n fire times (ms) of expr in tz after `from`; [] when it does not parse.
 * @param {unknown} expr
 * @param {string} tz
 * @param {number} from
 * @param {number} [n]
 * @returns {number[]}
 */
export function cronNextTimes(expr, tz, from, n = 3) {
  const p = parseCron(expr)
  if (!p.ok) return []
  const out = []
  for (let t = from; out.length < n;) {
    t = cronNext(p.sched, t, tz)
    if (!t) break
    out.push(t)
  }
  return out
}
