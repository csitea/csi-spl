/**
 * Fleet load bands per time slot (rdb 0362, spec 074 section 14; owner
 * HUM-10, t1 39155c5f msg 400721ab: "at least 2 time slots from 08:00 till
 * 20:00 and from 20:00 till 08:00 ... with the same ui as the current single
 * one").
 *
 * The hub keeps `slots`: [{name, from, to, low?, high?, runner_cpu_pct?,
 * runner_cpus?, boxes?}], "HH:MM" UTC, tiling the day; a value a slot leaves
 * out is the single band's. The card shows two slots: Day 08:00-20:00 UTC is
 * the single band (the fields the card always had) and Night 20:00-08:00 UTC
 * carries its own values, each empty = the day's. A night with no value of
 * its own sends `slots: null` (no slots: the single band all day).
 * Node tests import this file; the settings card and the mock hub do too.
 */

/** The card's two slots, UTC: the fleet runs on UTC (spec 074 section 14). */
export const FLEET_DAY_FROM = '08:00'
export const FLEET_NIGHT_FROM = '20:00'
/** store.MaxFleetSlots */
export const FLEET_SLOTS_MAX = 6

const CLOCK_RE = /^([01][0-9]|2[0-3]):[0-5][0-9]$/
const NAME_RE = /^[a-z][a-z0-9-]{0,15}$/
const BOX_RE = /^[a-z0-9][a-z0-9-]{0,31}$/

function intOrNull(v) {
  if (v === '' || v == null) return null
  const n = Number(v)
  return Number.isInteger(n) ? n : null
}

function minute(hhmm) {
  return CLOCK_RE.test(hhmm) ? Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3)) : -1
}

/** The name of the slot that holds `now` (UTC), '' when none does; as store.SlotAt. */
export function fleetSlotAt(slots, now) {
  const d = now instanceof Date ? now : new Date()
  const m = d.getUTCHours() * 60 + d.getUTCMinutes()
  for (const s of Array.isArray(slots) ? slots : []) {
    const from = minute(s && s.from)
    const to = minute(s && s.to)
    if (from < 0 || to < 0) continue
    if (from < to ? m >= from && m < to : m >= from || m < to) return String(s.name)
  }
  return ''
}

/** A wire slot's per-box bands → [{box, low, high, aim?, runnerCpuPct?, runnerCpus?}] sorted by box. */
function bandList(v) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return []
  const out = []
  for (const [box, b] of Object.entries(v)) {
    const low = intOrNull(b && b.low)
    const high = intOrNull(b && b.high)
    if (low == null || high == null) continue
    const band = { box: String(box), low, high }
    if (intOrNull(b.aim)) band.aim = intOrNull(b.aim)
    if (intOrNull(b.runner_cpu_pct)) band.runnerCpuPct = intOrNull(b.runner_cpu_pct)
    if (intOrNull(b.runner_cpus)) band.runnerCpus = intOrNull(b.runner_cpus)
    out.push(band)
  }
  return out.sort((a, b) => (a.box < b.box ? -1 : a.box > b.box ? 1 : 0))
}

/** A band list → the wire map; an empty aim / cap / count is left out. */
function bandMap(list) {
  const out = {}
  for (const b of Array.isArray(list) ? list : []) {
    const band = { low: Number(b.low), high: Number(b.high) }
    if (b.aim != null && b.aim !== '') band.aim = Number(b.aim)
    if (b.runnerCpuPct != null && b.runnerCpuPct !== '') band.runner_cpu_pct = Number(b.runnerCpuPct)
    if (b.runnerCpus != null && b.runnerCpus !== '') band.runner_cpus = Number(b.runnerCpus)
    out[b.box] = band
  }
  return out
}

/**
 * The night slot's own values from a GET body's `slots` (the slot named
 * "night"): {low, high, runnerCpuPct, runnerCpus} each a number or '' (= the
 * day's), and boxes, a band list ([] = the day's per-box bands).
 */
export function fleetNightOf(slots) {
  const n = (Array.isArray(slots) ? slots : []).find((s) => s && s.name === 'night') || {}
  const v = (x) => intOrNull(x) ?? ''
  return { low: v(n.low), high: v(n.high), runnerCpuPct: v(n.runner_cpu_pct), runnerCpus: v(n.runner_cpus), boxes: bandList(n.boxes) }
}

/** True when the night draft sets no value of its own. */
export function fleetNightEmpty(night) {
  const n = night || {}
  return ['low', 'high', 'runnerCpuPct', 'runnerCpus'].every((k) => n[k] === '' || n[k] == null) &&
    !(Array.isArray(n.boxes) && n.boxes.length)
}

/** The night draft → the PATCH `slots`: the day and night slots, or null when the night sets nothing. */
export function fleetSlotsWire(night) {
  if (fleetNightEmpty(night)) return null
  const nightSlot = { name: 'night', from: FLEET_NIGHT_FROM, to: FLEET_DAY_FROM }
  for (const [k, wire] of [['low', 'low'], ['high', 'high'], ['runnerCpuPct', 'runner_cpu_pct'], ['runnerCpus', 'runner_cpus']]) {
    if (night[k] !== '' && night[k] != null) nightSlot[wire] = Number(night[k])
  }
  if (Array.isArray(night.boxes) && night.boxes.length) nightSlot.boxes = bandMap(night.boxes)
  return [{ name: 'day', from: FLEET_DAY_FROM, to: FLEET_NIGHT_FROM }, nightSlot]
}

/** The PATCH `slots` when the night draft differs from the slots in force; undefined = unchanged. */
export function fleetSlotsPatch(savedSlots, night) {
  const want = fleetSlotsWire(night)
  const had = Array.isArray(savedSlots) && savedSlots.length ? savedSlots : null
  if (want == null) return had == null ? undefined : null
  /* the hub answers the slots in the order and key order fleetSlotsWire writes them */
  return had && JSON.stringify(had) === JSON.stringify(want) ? undefined : want
}

function bandOk(b) {
  const low = Number(b.low)
  const high = Number(b.high)
  const aim = intOrNull(b.aim)
  return Number.isInteger(low) && Number.isInteger(high) && low >= 1 && low <= 99 && high >= 2 && high <= 100 && low < high &&
    (aim == null || (aim >= low && aim <= high))
}

/** The hub's checkSlots on a wire slot list; base = the single band in force {low, high}. */
export function fleetSlotsOk(slots, base) {
  if (slots == null) return true
  if (!Array.isArray(slots)) return false
  if (slots.length === 0) return true
  if (slots.length < 2 || slots.length > FLEET_SLOTS_MAX) return false
  const keys = new Set(['name', 'from', 'to', 'low', 'high', 'runner_cpu_pct', 'runner_cpus', 'boxes'])
  const names = new Set()
  for (const s of slots) {
    if (!s || typeof s !== 'object' || Object.keys(s).some((k) => !keys.has(k))) return false
    if (!NAME_RE.test(s.name) || names.has(s.name) || minute(s.from) < 0 || minute(s.to) < 0 || s.from === s.to) return false
    names.add(s.name)
    const low = s.low ?? base.low
    const high = s.high ?? base.high
    if (!Number.isInteger(low) || !Number.isInteger(high) || low < 1 || low > 99 || high < 2 || high > 100 || low >= high) return false
    if (s.runner_cpu_pct != null && !(Number.isInteger(s.runner_cpu_pct) && s.runner_cpu_pct >= 1 && s.runner_cpu_pct <= 100)) return false
    if (s.runner_cpus != null && !(Number.isInteger(s.runner_cpus) && s.runner_cpus >= 0 && s.runner_cpus <= 256)) return false
    const bands = s.boxes == null ? {} : s.boxes
    if (typeof bands !== 'object' || Array.isArray(bands)) return false
    if (!Object.entries(bands).every(([box, b]) => BOX_RE.test(box) && b && bandOk(b))) return false
  }
  const sorted = slots.slice().sort((a, b) => minute(a.from) - minute(b.from))
  return sorted.every((s, i) => s.to === sorted[(i + 1) % sorted.length].from)
}
