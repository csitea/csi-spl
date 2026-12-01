// HUM-10 (t1 f77c9f87): the Boxes page's resources (middle pane) and their
// statistics (right pane). The WUI shows only what the hub serves: OS and
// run-times from the roster's boxes[] once the BOX-0 hello carries them, the
// load / memory / disk history from GET /v1/tenant/box-stats - and a plain
// "not reported" / "no history yet" otherwise, never made-up numbers.
//
// Run: node tests/unit/box-resources.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  BOX_RESOURCES, ageOf, agentCounts, agentStatRows, boxDisksOf, boxNetworkOf, boxNetworkRedacted, boxOsOf, boxResourceOf, boxRuntimesOf,
  boxStatsOf, boxSystemOf, currentOf, diskLine, diskTitle, diskUsedPct, factsReportedAt, formatKB, formatLoad, formatMB, hardwareSummary,
  hourDisksOf, isBoxStatsForbidden, isNoBoxStats, latestBoxStat, lowestDisk, osLine,
  LIVE_CORES_INLINE_MAX, liveCoresOf, liveMountsOf, liveSnapshotOf, liveTopDirsOf, uptimeOf,
} from '../../src/utils/box-resources.mjs'

describe('boxResourceOf', () => {
  it('keeps a known resource, drops anything else', () => {
    assert.deepEqual(BOX_RESOURCES, ['agents', 'hardware', 'system', 'os', 'runtimes', 'network'])
    for (const r of BOX_RESOURCES) assert.equal(boxResourceOf(r), r)
    assert.equal(boxResourceOf(['hardware', 'os']), 'hardware')
    assert.equal(boxResourceOf('people'), '')
    assert.equal(boxResourceOf(undefined), '')
  })
})

describe('box-stats read', () => {
  it('404 / 501 are "no history", 403 is "no permission", others neither', () => {
    assert.equal(isNoBoxStats({ status: 404 }), true)
    assert.equal(isNoBoxStats({ status: 501 }), true)
    assert.equal(isNoBoxStats({ status: 500 }), false)
    assert.equal(isNoBoxStats(null), false)
    assert.equal(isBoxStatsForbidden({ status: 403 }), true)
    assert.equal(isBoxStatsForbidden({ status: 404 }), false)
  })
  it('an absent or partial body reads as empty lists', () => {
    assert.deepEqual(boxStatsOf(null), { rows: [], hours: [] })
    assert.deepEqual(boxStatsOf({ rows: [{ box: 'box-a' }] }).hours, [])
  })
  it('the newest sample of the box wins, other boxes ignored', () => {
    const rows = [
      { box: 'box-a', at: '2026-10-04T10:00:00Z', cpus: 4 },
      { box: 'box-b', at: '2026-10-04T12:00:00Z', cpus: 8 },
      { box: 'box-a', at: '2026-10-04T11:00:00Z', cpus: 6 },
    ]
    assert.equal(latestBoxStat(rows, 'box-a').cpus, 6)
    assert.equal(latestBoxStat(rows, 'box-c'), null)
    assert.equal(latestBoxStat([], 'box-a'), null)
  })
  it('disks: absent until rdb 0118 (read as []), sorted by mount when served', () => {
    assert.deepEqual(boxDisksOf({ box: 'box-a' }), [])
    assert.deepEqual(boxDisksOf(null), [])
    assert.deepEqual(
      boxDisksOf({ disks: [{ mount: '/var', total_kb: 2048, avail_kb: 1024 }, { mount: '/', total_kb: 4096, avail_kb: 100, used_kb: 3800 }, { total_kb: 1 }] }),
      [{ mount: '/', totalKB: 4096, availKB: 100, usedKB: 3800 }, { mount: '/var', totalKB: 2048, availKB: 1024, usedKB: 0 }],
    )
  })
  it('hour disks (rdb 0121): the least free of the hour; an older hour has none', () => {
    assert.deepEqual(hourDisksOf({ hour: '2026-09-18T09:00:00Z' }), [])
    assert.deepEqual(hourDisksOf(null), [])
    assert.deepEqual(hourDisksOf({ disks: null }), [])
    assert.deepEqual(
      hourDisksOf({ disks: [{ mount: '/var', total_kb: 2048, avail_min_kb: 512 }, { mount: '/', total_kb: 4096, avail_min_kb: 100, used_max_kb: 3800 }, { avail_min_kb: 1 }] }),
      [{ mount: '/', totalKB: 4096, availKB: 100, usedKB: 3800 }, { mount: '/var', totalKB: 2048, availKB: 512, usedKB: 0 }],
    )
  })
  it('the Disk column: the mount nearest full, every mount on hover, "" with none', () => {
    const t = (/** @type {string} */ k, /** @type {Record<string, string>} */ a) => `${k}|${a.mount}|${a.pct}|${a.avail}|${a.total}`
    const big = { mount: '/', totalKB: 104857600, availKB: 52428800 }
    const tight = { mount: '/var', totalKB: 209715200, availKB: 10485760 }
    assert.equal(lowestDisk([]), null)
    assert.equal(lowestDisk(/** @type {any} */ (undefined)), null)
    assert.deepEqual(lowestDisk([big, tight]), tight, 'the highest Use% wins, not the least free bytes')
    assert.deepEqual(lowestDisk([{ mount: '/a', totalKB: 0, availKB: 0 }, big]), big, 'a zero-size mount never wins')
    assert.deepEqual(lowestDisk([{ mount: '/a', totalKB: 200, availKB: 100 }, { mount: '/b', totalKB: 100, availKB: 50 }]).mount, '/b')
    assert.equal(diskLine(tight, t), 'boxes.disk_val|/var|95|10 GiB|200 GiB')
    assert.equal(diskLine(null, t), '')
    assert.equal(diskTitle([big, tight], t), 'boxes.disk_val|/|50|50 GiB|100 GiB\nboxes.disk_val|/var|95|10 GiB|200 GiB')
    assert.equal(diskTitle([], t), undefined)
  })
  it("Use% is df's (c-542): used / (used + avail) rounded up, the reserved blocks left out", () => {
    // sat / on 2026-10-08 07:20Z: df -kP 30723076 13182232 16167984 45%
    const sat = { mount: '/', totalKB: 30723076, availKB: 16167984, usedKB: 13182232 }
    assert.equal(diskUsedPct(sat), 45, 'df printed 45%')
    assert.equal(diskUsedPct({ ...sat, usedKB: 0 }), 48, 'control: size - avail counts the reserved blocks and reads high')
    // a second box / 931638328 634268756 250010180 72% (df rounds 71.7 up)
    assert.equal(diskUsedPct({ mount: '/', totalKB: 931638328, availKB: 250010180, usedKB: 634268756 }), 72)
    assert.equal(diskUsedPct({ mount: '/a', totalKB: 0, availKB: 0 }), 0, 'a zero-size mount is 0%, not NaN')
    // the Now line picks the fullest by df's number: sat /mnt/data 67% over / 45% and /boot/efi 8%
    const data = { mount: '/mnt/data', totalKB: 102626232, availKB: 34616676, usedKB: 67991408 }
    const efi = { mount: '/boot/efi', totalKB: 126678, availKB: 117574, usedKB: 9104 }
    assert.equal(diskUsedPct(data), 67)
    assert.equal(diskUsedPct(efi), 8)
    assert.equal(lowestDisk([efi, sat, data]), data)
  })
  it('the hardware summary is sample-weighted; none without hours', () => {
    assert.equal(hardwareSummary([]), null)
    const s = hardwareSummary([
      { n: 1, load1_avg: 1, load1_peak: 2, mem_used_peak_kb: 100, mem_avail_min_kb: 50 },
      { n: 3, load1_avg: 3, load1_peak: 5, mem_used_peak_kb: 300, mem_avail_min_kb: 20 },
    ])
    assert.deepEqual(s, { samples: 4, load1Avg: 2.5, load1Peak: 5, memUsedPeakKB: 300, memAvailMinKB: 20 })
  })
})

describe('the current state (latest sample)', () => {
  it('none without a sample', () => assert.equal(currentOf(null), null))
  it('load vs cpus, memory used / free, swap, live agents, its time', () => {
    assert.deepEqual(currentOf({ at: '2026-10-04T12:00:00Z', load1: 1.5, cpus: 8, mem_total_kb: 1000, mem_avail_kb: 400, swap_used_kb: 10, agents_live: 3 }),
      { at: '2026-10-04T12:00:00Z', load1: 1.5, cpus: 8, memUsedKB: 600, memAvailKB: 400, swapUsedKB: 10, agentsLive: 3 })
  })
})

describe('OS and run-times from the hello', () => {
  it('none until the hub serves them', () => {
    assert.equal(boxOsOf({ online: true }), null)
    assert.equal(boxOsOf(null), null)
    assert.equal(boxOsOf({ os: {} }), null)
    assert.deepEqual(boxRuntimesOf({ online: true }), [])
    assert.deepEqual(boxRuntimesOf({ runtimes: ['go'] }), [])
  })
  it('as served: os fields, run-times sorted by name', () => {
    assert.deepEqual(boxOsOf({ os: { name: 'Debian', version: '13', kernel: '6.12', arch: 'amd64' } }),
      { name: 'Debian', version: '13', pretty: '', kernel: '6.12', arch: 'amd64' })
    assert.equal(osLine(boxOsOf({ os: { name: 'Debian', version: '13', pretty: 'Debian 13 (trixie)' } })), 'Debian 13 (trixie)')
    assert.equal(osLine(boxOsOf({ os: { name: 'Debian', version: '13' } })), 'Debian 13')
    assert.equal(osLine(boxOsOf({ os: { kernel: '6.12' } })), '6.12')
    assert.equal(osLine(null), '')
    assert.deepEqual(boxRuntimesOf({ runtimes: { node: '20.19', go: '1.24', docker: '' } }),
      [{ name: 'docker', version: '' }, { name: 'go', version: '1.24' }, { name: 'node', version: '20.19' }])
  })
})

describe('system and network snapshot (c-220 field names)', () => {
  it('none until reported', () => {
    assert.equal(boxSystemOf({}), null)
    assert.equal(boxNetworkOf({ network: 'x' }), null)
    assert.equal(factsReportedAt({}), '')
  })
  it('as served; a missing number stays null, not 0', () => {
    const s = boxSystemOf({ system: { hostname: 'h1', cpus: 8, mem_total_mb: 1024, state: 'degraded' } })
    assert.equal(s.hostname, 'h1')
    assert.equal(s.cpus, 8)
    assert.equal(s.memTotalMB, 1024)
    assert.equal(s.memAvailMB, null)
    assert.equal(s.state, 'degraded')
    assert.deepEqual(boxNetworkOf({ network: { ips: ['192.0.2.1', ''], dns: ['192.0.2.53'] } }), { ips: ['192.0.2.1'], gateway: '', dns: ['192.0.2.53'] })
    assert.equal(factsReportedAt({ facts_reported_at: '2026-10-04T00:00:00Z' }), '2026-10-04T00:00:00Z')
  })
  /* spec 071 T13b (SPL-6990): the hub withheld a shared box's network */
  it('network_redacted: only a literal true says withheld', () => {
    assert.equal(boxNetworkRedacted({ network_redacted: true }), true)
    assert.equal(boxNetworkRedacted({ network_redacted: 'true' }), false)
    assert.equal(boxNetworkRedacted({ network: { ips: ['192.0.2.1'] } }), false)
    assert.equal(boxNetworkRedacted(null), false)
    assert.equal(boxNetworkOf({ network_redacted: true }), null)
  })
})

describe('agents statistics', () => {
  const agents = [
    { id: 'GRK-03', label: 'GRK-03@box-a', online: false },
    { id: 'CLE-07', label: 'CLE-07@box-a', online: true },
    { id: 'AGY-02', label: 'AGY-02@box-a', online: true },
  ]
  it('online first then by id, with seated_at and the box hello', () => {
    const rows = agentStatRows(agents, { last_hello_at: '2026-10-04T10:00:00Z', seated_at: { 'CLE-07': '2026-10-01T00:00:00Z' } })
    assert.deepEqual(rows.map((r) => r.id), ['AGY-02', 'CLE-07', 'GRK-03'])
    assert.equal(rows[1].seatedAt, '2026-10-01T00:00:00Z')
    assert.equal(rows[0].seatedAt, '')
    assert.equal(rows[2].lastHello, '2026-10-04T10:00:00Z')
    assert.deepEqual(agentCounts(rows), { total: 3, online: 2, offline: 1 })
  })
  it('agent_presence (live) wins over the roster dot and the box hello', () => {
    const rows = agentStatRows(agents, {
      last_hello_at: '2026-10-04T10:00:00Z',
      agent_presence: { 'GRK-03': { state: 'online', last_seen: '2026-10-04T11:00:00Z' }, 'CLE-07': { state: 'offline', last_seen: null } },
    })
    const by = Object.fromEntries(rows.map((r) => [r.id, r]))
    assert.equal(by['GRK-03'].online, true)
    assert.equal(by['GRK-03'].lastHello, '2026-10-04T11:00:00Z')
    assert.equal(by['CLE-07'].online, false)
    assert.equal(by['CLE-07'].lastHello, '')
    assert.equal(by['AGY-02'].lastHello, '2026-10-04T10:00:00Z')
  })
  it('no detail: still one row per agent', () => {
    assert.equal(agentStatRows(agents, null).length, 3)
    assert.deepEqual(agentCounts([]), { total: 0, online: 0, offline: 0 })
  })
})

describe('formatting', () => {
  it('sizes, loads and ages', () => {
    assert.equal(formatKB(512), '512 KiB')
    assert.equal(formatKB(16384), '16 MiB')
    assert.equal(formatKB(1536), '1.5 MiB')
    assert.equal(formatKB(33554432), '32 GiB')
    assert.equal(formatKB(-1), '')
    assert.equal(formatMB(32768), '32 GiB')
    assert.equal(formatMB(null), '')
    assert.equal(formatLoad(1.234), '1.23')
    assert.equal(formatLoad(undefined), '')
    const now = Date.parse('2026-10-04T12:00:00Z')
    assert.equal(ageOf('2026-10-04T11:59:15Z', now), '45s')
    assert.equal(ageOf('2026-10-04T11:48:00Z', now), '12m')
    assert.equal(ageOf('2026-10-04T09:00:00Z', now), '3h')
    assert.equal(ageOf('2026-09-29T12:00:00Z', now), '5d')
    assert.equal(ageOf('', now), '')
  })
})

// Spec 071 8.5 item 2 + 8.8.1 "WUI BoxLiveSnapshot" (SPL-6318 row T16a): the
// live snapshot's view of a box's newest sample and snapshot - the htop
// header strip, every df -P mount with its Used column, du's top 10 with its
// own time, the partial / unreadable marks, and NO paths when the hub sets
// details_redacted. Red control: drop the Used column (usedKB) or ignore
// details_redacted in liveTopDirsOf: these fail.
describe('live snapshot (row T16a)', () => {
  const row = {
    box: 'box-x', at: '2026-11-30T10:00:00Z', load1: 1.5, load5: 1.25, load15: 1, cpus: 4,
    mem_total_kb: 8388608, mem_avail_kb: 2097152, swap_used_kb: 1024, agents_live: 2,
    disks: [
      { mount: '/var', total_kb: 2000, avail_kb: 500, used_kb: 1400, fstype: 'xfs' },
      { mount: '/', total_kb: 4000, avail_kb: 1000 },
    ],
    cpu_pct: 37.5, swap_total_kb: 4096, mem_buffers_kb: 512, mem_cached_kb: 1024, tasks_total: 200, tasks_running: 3, uptime_s: 90061,
  }
  const dirs = Array.from({ length: 12 }, (_, i) => ({ path: `/d${i}`, mount: '/', size_kb: (i + 1) * 100 }))
  const snap = {
    at: '2026-11-30T10:00:00Z', cpu_cores_pct: [10, 120, -5, 33.33], cpu_user_pct: 20, cpu_sys_pct: 10, cpu_iowait_pct: 2.5, tasks_threads: 900,
    top_dirs: [...dirs, { path: '/big', mount: '/var', size_kb: 99999, partial: true }],
    top_dirs_at: '2026-11-30T09:59:40Z', top_dirs_partial: true, top_dirs_unvisited: 4, top_dirs_unreadable: 2,
  }

  it('every mount as df -P lists it: Type, Used, Size, Avail, Use%', () => {
    const v = liveSnapshotOf(row, snap)
    assert.deepEqual(v.mounts, [
      { mount: '/', fstype: '', usedKB: 3000, totalKB: 4000, availKB: 1000, pct: 75 },
      { mount: '/var', fstype: 'xfs', usedKB: 1400, totalKB: 2000, availKB: 500, pct: 74 },
    ])
    assert.deepEqual(liveMountsOf({ box: 'b' }), [])
  })
  it('the htop header: CPU and its split, memory, swap, load, tasks, uptime', () => {
    const v = liveSnapshotOf(row, snap)
    assert.equal(v.at, row.at)
    assert.deepEqual([v.cpuPct, v.cpuUserPct, v.cpuSysPct, v.cpuIowaitPct], [37.5, 20, 10, 2.5])
    assert.deepEqual([v.memUsedKB, v.memTotalKB, v.memAvailKB, v.memPct, v.memBuffersKB, v.memCachedKB], [6291456, 8388608, 2097152, 75, 512, 1024])
    assert.deepEqual([v.swapUsedKB, v.swapTotalKB], [1024, 4096])
    assert.deepEqual([v.load1, v.load5, v.load15, v.cpus], [1.5, 1.25, 1, 4])
    assert.deepEqual([v.tasksTotal, v.tasksThreads, v.tasksRunning, v.agentsLive], [200, 900, 3, 2])
    assert.deepEqual(uptimeOf(v.uptimeS), { d: 1, hms: '01:01:01' })
    assert.equal(uptimeOf(null), null)
    assert.equal(uptimeOf(-1), null)
  })
  it('per-core bars clamp to 0..100; their chip summary', () => {
    const c = liveSnapshotOf(row, snap).cores
    assert.deepEqual(c.list, [10, 100, 0, 33.3])
    assert.deepEqual([c.n, c.avg, c.max], [4, 35.8, 100])
    assert.equal(LIVE_CORES_INLINE_MAX, 16)
    assert.deepEqual(liveCoresOf(undefined), { list: [], n: 0, avg: 0, max: 0 })
  })
  it('du: the top 10 largest first, its own time and marks', () => {
    const d = liveSnapshotOf(row, snap).dirs
    assert.equal(d.rows.length, 10)
    assert.deepEqual(d.rows[0], { path: '/big', mount: '/var', sizeKB: 99999, partial: true })
    assert.deepEqual(d.rows.slice(1, 3).map((r) => r.path), ['/d11', '/d10'])
    assert.deepEqual([d.at, d.partial, d.unvisited, d.unreadable, d.redacted], ['2026-11-30T09:59:40Z', true, 4, 2, false])
  })
  it('details_redacted: no paths, no du time or marks, whatever the body carried', () => {
    const d = liveTopDirsOf({ ...snap, details_redacted: true })
    assert.deepEqual(d, { at: '', partial: false, unvisited: 0, unreadable: 0, redacted: true, rows: [] })
  })
  it('an older box: no snapshot, no v2 scalars - nulls (a dash), never 0', () => {
    const old = { box: 'b', at: '2026-11-30T10:00:00Z', load1: 0.5, cpus: 2, mem_total_kb: 100, mem_avail_kb: 50, swap_used_kb: 0, agents_live: 0 }
    const v = liveSnapshotOf(old, null)
    assert.deepEqual([v.cpuPct, v.cpuUserPct, v.swapTotalKB, v.memBuffersKB, v.tasksTotal, v.tasksThreads, v.uptimeS], [null, null, null, null, null, null, null])
    assert.equal(v.cores.n, 0)
    assert.equal(v.dirs, null)
    assert.equal(liveSnapshotOf(null, snap), null)
  })
})
