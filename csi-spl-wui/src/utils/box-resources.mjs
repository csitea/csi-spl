// HUM-10 (t1 f77c9f87): the Boxes page is three panes - the boxes list (the
// sidebar's Boxes section), the resources of the selected box (agents,
// hardware, OS, run-times) and, on the right, statistics for the resource
// selected in the middle. The selection rides the URL (`?r=<resource>`), so a
// link, a reload and the phone's Back all land on the same pane.
//
// The WUI reads only what the hub serves: the roster (agents, seats, the box's
// last hello, and the box facts c-220 serves on `boxes[]`: os, runtimes,
// system, network, facts_reported_at, agent_presence) and GET
// /v1/tenant/box-stats (load + memory history, per-hour avg / peak). The facts
// are a troubleshooting snapshot, collected at most once a day (owner
// 7e013eab), so their age shows beside them. What the hub does not serve shows
// as "not reported yet" - never made-up values.

/** The resources a box's middle pane lists, in order. */
export const BOX_RESOURCES = ['agents', 'hardware', 'system', 'os', 'runtimes', 'network']

/**
 * The selected resource from a route query value ('' = none selected).
 * @param {unknown} q route.query.r
 * @returns {string}
 */
export function boxResourceOf(q) {
  const v = String(Array.isArray(q) ? q[0] : q || '')
  return BOX_RESOURCES.includes(v) ? v : ''
}

/**
 * A sample; the fields after `disks` are spec 071 8.6.1's htop header
 * scalars, absent on a box that does not send them yet.
 * @typedef {{ box: string, at: string, load1: number, load5: number, load15: number,
 *   cpus: number, mem_total_kb: number, mem_avail_kb: number, swap_used_kb: number,
 *   agents_live: number, disks?: { mount: string, total_kb: number, avail_kb: number, used_kb?: number, fstype?: string }[],
 *   cpu_pct?: number, swap_total_kb?: number, mem_buffers_kb?: number, mem_cached_kb?: number,
 *   tasks_total?: number, tasks_running?: number, uptime_s?: number }} BoxStat
 * A box's newest snapshot (spec 071 8.6.1 `store.BoxSnapshot`): GET
 * /v1/tenant/box-stats `snapshots[box]`, refresh `boxes[].snapshot`.
 * @typedef {{ at: string, cpu_cores_pct?: number[], cpu_user_pct?: number, cpu_sys_pct?: number,
 *   cpu_iowait_pct?: number, tasks_threads?: number,
 *   top_dirs?: { path: string, mount: string, size_kb: number, partial?: boolean }[],
 *   top_dirs_at?: string, top_dirs_partial?: boolean, top_dirs_unvisited?: number,
 *   top_dirs_unreadable?: number, details_redacted?: boolean }} BoxSnapshot
 * A box's state in a refresh answer (spec 071 7.4).
 * @typedef {'fresh' | 'recent' | 'stale' | 'never'} BoxRefreshState
 * @typedef {{ box: string, hour: string, n: number, cpus: number, load1_avg: number,
 *   load1_peak: number, mem_used_avg_kb: number, mem_used_peak_kb: number,
 *   mem_avail_min_kb: number, agents_avg: number, agents_peak: number,
 *   disks?: { mount: string, total_kb: number, avail_min_kb: number, used_max_kb?: number }[] }} BoxStatHour
 */

/**
 * The box-stats read as the pane needs it: rows (raw samples) and hours (one
 * per UTC hour, avg / peak), each [] when absent.
 * @param {{ rows?: unknown[], hours?: unknown[] } | null | undefined} body
 * @returns {{ rows: BoxStat[], hours: BoxStatHour[] }}
 */
export function boxStatsOf(body) {
  const rows = Array.isArray(body && body.rows) ? /** @type {BoxStat[]} */ (body.rows) : []
  const hours = Array.isArray(body && body.hours) ? /** @type {BoxStatHour[]} */ (body.hours) : []
  return { rows, hours }
}

/**
 * The newest snapshot per box from a box-stats read (`snapshots: {<box>:
 * ...}`, spec 071 8.6.1); {} from a hub that serves none.
 * @param {{ snapshots?: unknown } | null | undefined} body
 * @returns {Record<string, BoxSnapshot>}
 */
export function boxSnapshotsOf(body) {
  const s = body && body.snapshots
  if (!s || typeof s !== 'object' || Array.isArray(s)) return {}
  /** @type {Record<string, BoxSnapshot>} */
  const out = {}
  for (const [box, v] of Object.entries(s)) {
    if (box && v && typeof v === 'object' && !Array.isArray(v)) out[box] = /** @type {BoxSnapshot} */ (v)
  }
  return out
}

const REFRESH_STATES = ['fresh', 'recent', 'stale', 'never']

/**
 * Fold a refresh answer (POST /v1/tenant/box-stats/refresh: {asked_at,
 * wait_ms, boxes: [{box, state, row, snapshot}]}, spec 071 7.6.2) into the
 * page's samples and snapshots: every box keeps the rows it had (7.4 "a box
 * is never blanked by a refresh"), a box's answered row is added once, its
 * snapshot replaced when the answer carries one, and its state kept. A
 * `stale` box keeps its last row and reads stale.
 * @param {BoxStat[]} rows the page's samples
 * @param {Record<string, BoxSnapshot>} snapshots the page's snapshots
 * @param {unknown} answer the route's body
 * @returns {{ rows: BoxStat[], snapshots: Record<string, BoxSnapshot>, states: Record<string, BoxRefreshState> }}
 */
export function mergeBoxRefresh(rows, snapshots, answer) {
  const list = Array.isArray(rows) ? rows.slice() : []
  const snaps = { ...(snapshots || {}) }
  /** @type {Record<string, BoxRefreshState>} */
  const states = {}
  const a = objOf(answer)
  const seen = new Set(list.map((r) => `${r.box}\n${r.at}`))
  for (const raw of a && Array.isArray(a.boxes) ? a.boxes : []) {
    const b = objOf(raw)
    const box = b ? str(b.box) : ''
    if (!b || !box) continue
    const state = str(b.state)
    if (REFRESH_STATES.includes(state)) states[box] = /** @type {BoxRefreshState} */ (state)
    const row = objOf(b.row)
    if (row && row.at && !seen.has(`${box}\n${row.at}`)) {
      list.push(/** @type {BoxStat} */ ({ ...row, box }))
      seen.add(`${box}\n${row.at}`)
    }
    const snap = objOf(b.snapshot)
    if (snap) snaps[box] = /** @type {BoxSnapshot} */ (/** @type {unknown} */ (snap))
  }
  return { rows: list, snapshots: snaps, states }
}

/**
 * A reader without audit.read gets 403: the statistics are the operators'.
 * @param {unknown} err
 */
export function isBoxStatsForbidden(err) {
  return Number(err && /** @type {{ status?: number }} */ (err).status) === 403
}

/**
 * The disks of one sample (rdb 0118), sorted by mount; [] while the hub does
 * not serve them yet (c-202: read `disks ?? []`).
 * usedKB is df's Used (c-542), 0 from a box that does not send it.
 * @param {BoxStat | null | undefined} row
 * @returns {{ mount: string, totalKB: number, availKB: number, usedKB: number }[]}
 */
export function boxDisksOf(row) {
  const list = row && Array.isArray(row.disks) ? row.disks : []
  return list
    .filter((d) => d && d.mount)
    .map((d) => ({ mount: String(d.mount), totalKB: Number(d.total_kb) || 0, availKB: Number(d.avail_kb) || 0, usedKB: Number(d.used_kb) || 0 }))
    .sort((a, b) => a.mount.localeCompare(b.mount))
}

/**
 * The disks of one hour (rdb 0121: per mount the largest size and the least
 * free and the most used of the hour), sorted by mount; [] for an hour from
 * before the hub reported disks.
 * @param {BoxStatHour | null | undefined} hour
 * @returns {{ mount: string, totalKB: number, availKB: number, usedKB: number }[]}
 */
export function hourDisksOf(hour) {
  const list = hour && Array.isArray(hour.disks) ? hour.disks : []
  return list
    .filter((d) => d && d.mount)
    .map((d) => ({ mount: String(d.mount), totalKB: Number(d.total_kb) || 0, availKB: Number(d.avail_min_kb) || 0, usedKB: Number(d.used_max_kb) || 0 }))
    .sort((a, b) => a.mount.localeCompare(b.mount))
}

/**
 * A mount's Use% as df prints it (c-542): used / (used + avail), rounded up.
 * The root-reserved blocks are in the size but neither used nor available,
 * so 1 - avail / size reads higher than df (sat /: 47% for df's 45%). A
 * sample without usedKB (a box from before it) falls back to size - avail.
 * @param {{ totalKB: number, availKB: number, usedKB?: number }} d
 */
export function diskUsedPct(d) {
  const df = Number(d.usedKB) > 0
  const used = df ? Number(d.usedKB) : Math.max(0, d.totalKB - d.availKB)
  const base = df ? used + d.availKB : d.totalKB
  return base > 0 ? Math.ceil((used * 100) / base) : 0
}

/**
 * The mount nearest full (the highest Use%, then the least free), or null
 * with no disks: what a one-cell Disk column shows. A zero-size mount never
 * wins.
 * @param {{ mount: string, totalKB: number, availKB: number, usedKB?: number }[]} disks
 */
export function lowestDisk(disks) {
  const pct = (/** @type {{ totalKB: number, availKB: number, usedKB?: number }} */ d) => (d.totalKB > 0 ? diskUsedPct(d) : -1)
  let best = null
  for (const d of Array.isArray(disks) ? disks : []) {
    if (!best || pct(d) > pct(best) || (pct(d) === pct(best) && d.availKB < best.availKB)) best = d
  }
  return best
}

/**
 * One mount in one line, "/: 45% used, 15 GiB free of 29 GiB" ('' for none),
 * and every mount one a line for the hover (undefined for none, so no empty
 * tooltip).
 * @param {{ mount: string, totalKB: number, availKB: number, usedKB?: number } | null} d
 * @param {(key: string, args: Record<string, string>) => string} t vue-i18n t
 */
export function diskLine(d, t) {
  return d ? t('boxes.disk_val', { mount: d.mount, pct: String(diskUsedPct(d)), avail: formatKB(d.availKB), total: formatKB(d.totalKB) }) : ''
}

/**
 * @param {{ mount: string, totalKB: number, availKB: number, usedKB?: number }[]} disks
 * @param {(key: string, args: Record<string, string>) => string} t
 */
export function diskTitle(disks, t) {
  return Array.isArray(disks) && disks.length ? disks.map((d) => diskLine(d, t)).join('\n') : undefined
}

/**
 * A hub without the box-stats route (404) or whose store keeps no stats (501)
 * is the plain "no history yet" state, not an error.
 * @param {unknown} err
 */
export function isNoBoxStats(err) {
  const s = Number(err && /** @type {{ status?: number }} */ (err).status)
  return s === 404 || s === 501
}

/**
 * The newest sample of one box: what the middle pane's Hardware row reads
 * (CPUs, memory). null when the box never sent one.
 * @param {BoxStat[]} rows
 * @param {string} box
 * @returns {BoxStat | null}
 */
export function latestBoxStat(rows, box) {
  let best = null
  for (const r of Array.isArray(rows) ? rows : []) {
    if (!r || (box && r.box !== box)) continue
    if (!best || String(r.at) > String(best.at)) best = r
  }
  return best
}

/** @param {unknown} v @returns {Record<string, unknown> | null} */
const objOf = (v) => (v && typeof v === 'object' && !Array.isArray(v) ? /** @type {Record<string, unknown>} */ (v) : null)
/** @param {unknown} v */
const str = (v) => (v === null || v === undefined ? '' : String(v))
/** @param {unknown} v @returns {number | null} */
const num = (v) => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v))
/** @param {unknown} v @returns {string[]} */
const strs = (v) => (Array.isArray(v) ? v.map(str).filter(Boolean) : [])

/**
 * The box's CURRENT state (owner ba10751d: "present also the current info"),
 * from its latest box-stats sample (a 5-minute tick), apart from the daily
 * facts: load1 against the CPUs, memory used / free, swap in use, live
 * agents and when the sample was taken. null with no sample.
 * @param {BoxStat | null | undefined} row latestBoxStat()
 */
export function currentOf(row) {
  if (!row) return null
  const total = Number(row.mem_total_kb) || 0
  const avail = Number(row.mem_avail_kb) || 0
  return {
    at: str(row.at),
    load1: Number(row.load1) || 0,
    cpus: Number(row.cpus) || 0,
    memUsedKB: Math.max(0, total - avail),
    memAvailKB: avail,
    swapUsedKB: Number(row.swap_used_kb) || 0,
    agentsLive: Number(row.agents_live) || 0,
  }
}

/**
 * RAM used as a percent of what the box has, from currentOf() (spec 071
 * 7.4.1): used / (used + avail), rounded up as diskUsedPct rounds; 0 with no
 * memory reported.
 * @param {{ memUsedKB: number, memAvailKB: number } | null | undefined} cur currentOf()
 */
export function memUsedPct(cur) {
  const used = Number(cur && cur.memUsedKB) || 0
  const base = used + (Number(cur && cur.memAvailKB) || 0)
  return base > 0 ? Math.ceil((used * 100) / base) : 0
}

/**
 * The box's OS as the hub reports it (`boxes[].os`: name, version, pretty,
 * kernel, arch), or null when the hub reports none.
 * @param {{ os?: unknown } | null | undefined} detail roster.boxes[box]
 * @returns {{ name: string, version: string, pretty: string, kernel: string, arch: string } | null}
 */
export function boxOsOf(detail) {
  const o = objOf(detail && detail.os)
  if (!o) return null
  const out = { name: str(o.name), version: str(o.version), pretty: str(o.pretty), kernel: str(o.kernel), arch: str(o.arch) }
  return Object.values(out).some(Boolean) ? out : null
}

/**
 * The OS in one line for the middle pane: its pretty name, else name and
 * version, else the kernel ('' when none).
 * @param {{ name: string, version: string, pretty: string, kernel: string } | null} os
 */
export function osLine(os) {
  if (!os) return ''
  return os.pretty || [os.name, os.version].filter(Boolean).join(' ') || os.kernel
}

/**
 * The box's system snapshot (`boxes[].system`), or null when not reported.
 * Numbers stay null when a field is missing, so the pane can say so.
 * @param {{ system?: unknown } | null | undefined} detail roster.boxes[box]
 */
export function boxSystemOf(detail) {
  const o = objOf(detail && detail.system)
  if (!o) return null
  return {
    hostname: str(o.hostname),
    timezone: str(o.timezone),
    bootAt: str(o.boot_at),
    cpus: num(o.cpus),
    cpuModel: str(o.cpu_model),
    load: str(o.load),
    memTotalMB: num(o.mem_total_mb),
    memAvailMB: num(o.mem_avail_mb),
    swapTotalMB: num(o.swap_total_mb),
    swapFreeMB: num(o.swap_free_mb),
    state: str(o.state),
  }
}

/**
 * The box's network snapshot (`boxes[].network`: ips, gateway, dns), or null
 * when not reported.
 * @param {{ network?: unknown } | null | undefined} detail roster.boxes[box]
 */
export function boxNetworkOf(detail) {
  const o = objOf(detail && detail.network)
  if (!o) return null
  return { ips: strs(o.ips), gateway: str(o.gateway), dns: strs(o.dns) }
}

/**
 * Spec 071 row T13b (SPL-6990): true when the hub withheld the box's network
 * facts from this reader (`boxes[].network_redacted`, the T13 directory
 * gate: a shared box's addresses reach only its operator or owner admin).
 * @param {{ network_redacted?: unknown } | null | undefined} detail roster.boxes[box]
 */
export function boxNetworkRedacted(detail) {
  return Boolean(detail && detail.network_redacted === true)
}

/**
 * When the box last collected its facts (`facts_reported_at`), '' when never.
 * @param {{ facts_reported_at?: unknown } | null | undefined} detail
 */
export function factsReportedAt(detail) {
  return str(detail && detail.facts_reported_at)
}

/**
 * The box's run-times as the hub reports them (`boxes[].runtimes`: name ->
 * version), sorted by name; [] when the hub reports none.
 * @param {{ runtimes?: unknown } | null | undefined} detail roster.boxes[box]
 * @returns {{ name: string, version: string }[]}
 */
export function boxRuntimesOf(detail) {
  const rt = detail && detail.runtimes
  if (!rt || typeof rt !== 'object' || Array.isArray(rt)) return []
  return Object.entries(/** @type {Record<string, unknown>} */ (rt))
    .filter(([name]) => name)
    .map(([name, version]) => ({ name, version: String(version ?? '') }))
    .sort((a, b) => a.name.localeCompare(b.name))
}

/**
 * Megabytes as a short binary size: 512 -> "512 MiB", 32768 -> "32 GiB".
 * '' for a missing value.
 * @param {number | null} mb
 */
export function formatMB(mb) {
  return mb === null || mb === undefined ? '' : formatKB(Number(mb) * 1024)
}

/**
 * Kilobytes as a short binary size: 16384 -> "16 MiB", 33554432 -> "32 GiB".
 * @param {number} kb
 */
export function formatKB(kb) {
  const n = Number(kb)
  if (!Number.isFinite(n) || n < 0) return ''
  const units = ['KiB', 'MiB', 'GiB', 'TiB']
  let v = n
  let i = 0
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024
    i++
  }
  return `${v >= 10 || i === 0 ? Math.round(v) : v.toFixed(1)} ${units[i]}`
}

/* Spec 071 8.5 (SPL-6318 row T16a): BoxLiveSnapshot shows a box's newest
   sample and snapshot as htop and df show them, and du's top 10 with its own
   time. Above this many cores the per-core bars fold into one chip with an
   expand toggle. */
export const LIVE_CORES_INLINE_MAX = 16

/** @param {number} v */
const clampPct = (v) => Math.min(100, Math.max(0, v))

/**
 * Every mount of one sample as `df -P` lists it (spec 071 8.3.1), sorted by
 * mount: Type (fstype, '' when the box did not send it), Used (df's used_kb,
 * else size - avail from a box that predates it), Size, Avail and Use% (df's
 * Capacity, diskUsedPct). [] with no disks.
 * @param {BoxStat | null | undefined} row
 * @returns {{ mount: string, fstype: string, usedKB: number, totalKB: number, availKB: number, pct: number }[]}
 */
export function liveMountsOf(row) {
  const list = row && Array.isArray(row.disks) ? row.disks : []
  return list
    .filter((d) => d && d.mount)
    .map((d) => {
      const totalKB = Number(d.total_kb) || 0
      const availKB = Number(d.avail_kb) || 0
      const dfUsed = Number(d.used_kb) || 0
      const usedKB = dfUsed > 0 ? dfUsed : Math.max(0, totalKB - availKB)
      return { mount: String(d.mount), fstype: str(d.fstype), usedKB, totalKB, availKB, pct: diskUsedPct({ totalKB, availKB, usedKB: dfUsed }) }
    })
    .sort((a, b) => a.mount.localeCompare(b.mount))
}

/**
 * The du part of a snapshot (spec 071 8.3.2, 8.7.2): the top 10 by size
 * (largest first), its own time, the partial / unvisited / unreadable marks,
 * and `redacted` when the hub withheld the paths (details_redacted: no rows,
 * however many the body carried). null with no snapshot.
 * @param {BoxSnapshot | null | undefined} snap
 */
export function liveTopDirsOf(snap) {
  const s = objOf(snap)
  if (!s) return null
  const redacted = s.details_redacted === true
  const rows = redacted || !Array.isArray(s.top_dirs)
    ? []
    : s.top_dirs
      .map(objOf)
      .filter((d) => d && d.path)
      .map((d) => ({ path: str(d && d.path), mount: str(d && d.mount), sizeKB: Number(d && d.size_kb) || 0, partial: Boolean(d && d.partial) }))
      .sort((a, b) => b.sizeKB - a.sizeKB || a.path.localeCompare(b.path))
      .slice(0, 10)
  return {
    at: redacted ? '' : str(s.top_dirs_at),
    partial: !redacted && s.top_dirs_partial === true,
    unvisited: redacted ? 0 : Number(s.top_dirs_unvisited) || 0,
    unreadable: redacted ? 0 : Number(s.top_dirs_unreadable) || 0,
    redacted,
    rows,
  }
}

/**
 * The per-core CPU % as bars take them (0..100, one decimal), and their
 * summary for the folded chip: count, average and busiest.
 * @param {unknown} cores snapshot.cpu_cores_pct
 */
export function liveCoresOf(cores) {
  const list = (Array.isArray(cores) ? cores : []).map((v) => Math.round(clampPct(Number(v) || 0) * 10) / 10)
  const n = list.length
  const avg = n ? Math.round((list.reduce((a, b) => a + b, 0) / n) * 10) / 10 : 0
  return { list, n, avg, max: n ? Math.max(...list) : 0 }
}

/**
 * What BoxLiveSnapshot draws from a box's newest sample (`row`) and its
 * snapshot (spec 071 8.3.3, 8.5): the htop header strip, the df mounts and
 * the du top 10. A value the box did not send is null (a dash), never 0;
 * without a snapshot the breakdown, cores and threads are null / [] and
 * `dirs` is null. null with no sample.
 * @param {BoxStat | null | undefined} row latestBoxStat()
 * @param {BoxSnapshot | null | undefined} snap the box's snapshots[] entry
 */
export function liveSnapshotOf(row, snap) {
  const cur = currentOf(row)
  if (!row || !cur) return null
  const s = objOf(snap)
  return {
    at: cur.at,
    cpuPct: num(row.cpu_pct),
    cpuUserPct: s ? num(s.cpu_user_pct) : null,
    cpuSysPct: s ? num(s.cpu_sys_pct) : null,
    cpuIowaitPct: s ? num(s.cpu_iowait_pct) : null,
    cores: liveCoresOf(s && s.cpu_cores_pct),
    cpus: cur.cpus,
    load1: cur.load1,
    load5: Number(row.load5) || 0,
    load15: Number(row.load15) || 0,
    memTotalKB: Number(row.mem_total_kb) || 0,
    memUsedKB: cur.memUsedKB,
    memAvailKB: cur.memAvailKB,
    memPct: memUsedPct(cur),
    memBuffersKB: num(row.mem_buffers_kb),
    memCachedKB: num(row.mem_cached_kb),
    swapUsedKB: cur.swapUsedKB,
    swapTotalKB: num(row.swap_total_kb),
    tasksTotal: num(row.tasks_total),
    tasksRunning: num(row.tasks_running),
    tasksThreads: s ? num(s.tasks_threads) : null,
    agentsLive: cur.agentsLive,
    uptimeS: num(row.uptime_s),
    mounts: liveMountsOf(row),
    dirs: liveTopDirsOf(s),
  }
}

/**
 * Uptime as htop prints it: whole days, then hh:mm:ss ({ d: 3, hms:
 * '04:05:06' }); null for a missing or negative value.
 * @param {number | null} s seconds
 */
export function uptimeOf(s) {
  const n = Number(s)
  if (s === null || s === undefined || !Number.isFinite(n) || n < 0) return null
  const t = Math.floor(n)
  const pad = (/** @type {number} */ v) => String(v).padStart(2, '0')
  return { d: Math.floor(t / 86400), hms: `${pad(Math.floor((t % 86400) / 3600))}:${pad(Math.floor((t % 3600) / 60))}:${pad(t % 60)}` }
}

/**
 * A load average with two decimals ("" for a missing value).
 * @param {number} v
 */
export function formatLoad(v) {
  const n = Number(v)
  return v !== null && v !== undefined && Number.isFinite(n) ? n.toFixed(2) : ''
}

/**
 * How long ago an RFC 3339 instant was, as a compact age: "45s", "12m",
 * "3h", "5d". "" for no (or an unparsable) instant.
 * @param {string} at
 * @param {number} [now] epoch ms
 */
export function ageOf(at, now = Date.now()) {
  const t = Date.parse(String(at || ''))
  if (!Number.isFinite(t)) return ''
  const s = Math.max(0, Math.floor((now - t) / 1000))
  if (s < 60) return `${s}s`
  if (s < 3600) return `${Math.floor(s / 60)}m`
  if (s < 86400) return `${Math.floor(s / 3600)}h`
  return `${Math.floor(s / 86400)}d`
}

/**
 * One row per agent on the box for the Agents statistics: the info the hub
 * already has - id, state, when its current holder was seated (seated_at,
 * rdb 0107) and when it was last seen. The hub's live `agent_presence`
 * (state, last_seen) wins over the roster's online dot and the box's last
 * hello when it names the agent. Online first, then by id.
 * @param {{ id: string, label: string, online: boolean }[]} agents BoxRow.agents
 * @param {{ last_hello_at?: string, seated_at?: Record<string, string>, agent_presence?: Record<string, { state?: string, last_seen?: string | null }> } | null | undefined} detail roster.boxes[box]
 * @returns {{ id: string, label: string, online: boolean, seatedAt: string, lastHello: string }[]}
 */
export function agentStatRows(agents, detail) {
  const seated = (detail && detail.seated_at) || {}
  const presence = objOf(detail && detail.agent_presence) || {}
  const lastHello = str(detail && detail.last_hello_at)
  return (Array.isArray(agents) ? agents : [])
    .map((a) => {
      const p = objOf(presence[a.id])
      const online = p && p.state ? p.state === 'online' : Boolean(a.online)
      const seen = p && 'last_seen' in p ? str(p.last_seen) : lastHello
      return { id: a.id, label: a.label, online, seatedAt: str(seated[a.id]), lastHello: seen }
    })
    .sort((a, b) => (Number(b.online) - Number(a.online)) || a.id.localeCompare(b.id))
}

/**
 * The agents summary the Agents statistics lead with: total, online, offline.
 * @param {{ online: boolean }[]} rows
 */
export function agentCounts(rows) {
  const list = Array.isArray(rows) ? rows : []
  const online = list.filter((r) => r.online).length
  return { total: list.length, online, offline: list.length - online }
}

/**
 * The Hardware summary over the history: sample count, sample-weighted
 * average load1, peak load1, peak used memory and the lowest free memory.
 * null with no hours.
 * @param {BoxStatHour[]} hours
 */
export function hardwareSummary(hours) {
  const list = Array.isArray(hours) ? hours : []
  if (list.length === 0) return null
  let n = 0
  let loadSum = 0
  let loadPeak = 0
  let memPeak = 0
  let availMin = Infinity
  for (const h of list) {
    const k = Number(h.n) || 0
    n += k
    loadSum += (Number(h.load1_avg) || 0) * k
    loadPeak = Math.max(loadPeak, Number(h.load1_peak) || 0)
    memPeak = Math.max(memPeak, Number(h.mem_used_peak_kb) || 0)
    availMin = Math.min(availMin, Number(h.mem_avail_min_kb) || 0)
  }
  return { samples: n, load1Avg: n ? loadSum / n : 0, load1Peak: loadPeak, memUsedPeakKB: memPeak, memAvailMinKB: Number.isFinite(availMin) ? availMin : 0 }
}
