// Spec 071 7.4.1 (SPL-6239 row T9; owner HUM-10, t1 78f0138c, msg f87c349b):
// Monitoring > Boxes opens with one table, one row per box, one column per
// key attribute. This builds the rows from what the page already reads: the
// roster's box rows (box-rows.mjs, in the page's order) and today's
// GET /v1/tenant/box-stats samples. Every number is the box's NEWEST sample
// (latestBoxStat), the same row its card below shows, so the table and the
// details never disagree; a box with no sample has `sample: null`, never 0.
//
// Spec 071 8.5 (SPL-6239 row T15; owner msgs b27fa22f, c5acabfa, ed55626d:
// the ACTUAL values "as they would be shown from the htop and du cmds", "at
// the moment the snaphot of their values where taken"): CPU %, Load / CPUs,
// RAM used / total (%), Swap used / total, the fullest mount's used / size
// (df Use%), the snapshot's time, and the refresh's State (7.4). A value the
// box did not send (cpu_pct, swap_total_kb from an older box) is null, shown
// as a dash, never a 0.
import { boxDisksOf, currentOf, diskUsedPct, latestBoxStat, lowestDisk, memUsedPct } from './box-resources.mjs'
import { isoDate, isoDateTime, isoDateTimeSec } from './date-iso.mjs'

/**
 * @typedef {{ at: string, cpuPct: number | null, load1: number, load5: number, load15: number,
 *   cpus: number, ramUsedKB: number, ramTotalKB: number, ramPct: number,
 *   swapUsedKB: number, swapTotalKB: number | null,
 *   disk: { mount: string, usedKB: number, totalKB: number, pct: number } | null,
 *   agentsLive: number }} BoxSummarySample
 * @typedef {{ id: string, tag: string, online: boolean, sample: BoxSummarySample | null,
 *   state: import('./box-resources.mjs').BoxRefreshState | '' }} BoxSummaryRow
 */

/**
 * One summary row per box, in the order given; `states` is the last
 * refresh's answer per box (mergeBoxRefresh), '' before any.
 * @param {{ id: string, tag: string, online: boolean }[]} boxes the page's rows, online first
 * @param {import('./box-resources.mjs').BoxStat[]} stats the box-stats rows
 * @param {Record<string, import('./box-resources.mjs').BoxRefreshState>} [states]
 * @returns {BoxSummaryRow[]}
 */
export function boxSummaryRows(boxes, stats, states = {}) {
  return (Array.isArray(boxes) ? boxes : []).map((b) => ({
    id: b.id,
    tag: b.tag,
    online: Boolean(b.online),
    sample: summarySampleOf(latestBoxStat(stats, b.id)),
    state: (states && states[b.id]) || '',
  }))
}

/** @param {unknown} v @returns {number | null} */
const optNum = (v) => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v))

/**
 * The table's readings of one sample, or null with none.
 * @param {import('./box-resources.mjs').BoxStat | null} row
 * @returns {BoxSummarySample | null}
 */
export function summarySampleOf(row) {
  const cur = currentOf(row)
  if (!row || !cur) return null
  const d = lowestDisk(boxDisksOf(row))
  return {
    at: cur.at,
    cpuPct: optNum(row.cpu_pct),
    load1: cur.load1,
    load5: Number(row.load5) || 0,
    load15: Number(row.load15) || 0,
    cpus: cur.cpus,
    ramUsedKB: cur.memUsedKB,
    ramTotalKB: Number(row.mem_total_kb) || 0,
    ramPct: memUsedPct(cur),
    swapUsedKB: cur.swapUsedKB,
    swapTotalKB: optNum(row.swap_total_kb),
    disk: d ? { mount: d.mount, usedKB: d.usedKB > 0 ? d.usedKB : Math.max(0, d.totalKB - d.availKB), totalKB: d.totalKB, pct: diskUsedPct(d) } : null,
    agentsLive: cur.agentsLive,
  }
}

/**
 * When a snapshot was taken, in the viewer's zone: "HH:MM:SS" for today,
 * "YYYY-MM-DD HH:MM" for an older day; '' for no time.
 * @param {string} at RFC 3339
 * @param {number} [now] epoch ms
 */
export function snapshotTime(at, now = Date.now()) {
  const full = isoDateTimeSec(at)
  if (!full) return ''
  return isoDate(at) === isoDate(new Date(now).toISOString()) ? full.slice(11) : isoDateTime(at)
}
