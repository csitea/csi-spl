/** lde mock tenant. No product hostname. */

import { storageGetJson } from './prefs.mjs'

const T0 = '2026-09-18T10:00:00Z'

/* The lde mock #lobby id (the welcome topic below) is MOCK_LOBBY_TASK_ID in
   mock-ids.mjs, apart so the live first screen does not load this file. */

const MOCK_ME = { id: 'HUM-1', box: 'box-wui', display: 'HUM-1@box-wui' }

export const MOCK_CHANNELS = [
  { channel_id: 'lobby', name: 'lobby', created_by: 'HUM-1' },
  { channel_id: 'alerts', name: 'alerts', created_by: 'HUM-1' },
  /* SPL-9232 (spec 039): the default #issues channel, one topic per issue
     (spool-client-mock.mjs mockIssueTopics); feedback stays last, the
     perf fixture's anchor (src/node/test/perf-fixture.mjs) */
  { channel_id: 'issues', name: 'issues', created_by: 'hub' },
  { channel_id: 'feedback', name: 'feedback', created_by: 'hub' },
]

export const MOCK_ROSTER = {
  'box-a': ['CLE-07', 'GRK-03'],
  'box-b': ['CLE-07', 'AGY-02'],
  // CLE-77799: a third machine box, so the Boxes section shows more than one
  // (owner: "later on we will have more boxes than the current one box").
  'box-desk': ['CLE-11'],
  // HUM-1 is the viewer; the others are tenant members to invite.
  'box-wui': ['HUM-1', 'HUM-2', 'HUM-12', 'HUM-3'],
}

const MOCK_ONLINE = ['CLE-07@box-a', 'GRK-03@box-a', 'CLE-11@box-desk', 'HUM-1@box-wui']

/* CLE-77794: the People section's per-member detail (view-v1 §4.1 humans[]):
   owner flag, free-text interests and last_seen. No personal names (dist
   hygiene): HUM-2's display_name is the placeholder, which the hub-note twin
   (mockNoteNonMembers, SPL-2426) shows instead of the id. */
export const MOCK_HUMANS = [
  { human_id: 'HUM-1', owner: true, interests: 'Go, Postgres, mountain biking', last_seen: T0 },
  { human_id: 'HUM-2', display_name: 'FirstName LastName', interests: 'Type systems, tea gardens' },
  { human_id: 'HUM-12' },
  { human_id: 'HUM-3', interests: 'Distributed systems, trail running' },
]

/* HUM-10 (t1 f77c9f87, d1d9bcd3): the box facts the hub serves on boxes[]
   (c-220's field names). Only box-desk reported them, so the Boxes page shows
   both a reported box and an unreported one (box-a, box-b: "not reported
   yet"). Documentation-range addresses (RFC 5737), a generic hostname. */
const MOCK_DESK_FACTS = {
  os: { name: 'Debian GNU/Linux', version: '13', pretty: 'Debian GNU/Linux 13 (trixie)', kernel: '6.12.0-cloud-amd64', arch: 'x86_64' },
  runtimes: { go: '1.24.4', node: '20.19.2', git: '2.47.2', docker: '28.3.0', claude: '2.1.0', spool: 'v8.9.5' },
  system: {
    hostname: 'desk-01', timezone: 'UTC', boot_at: '2026-09-15T08:00:00Z', cpus: 8, cpu_model: 'Example CPU @ 2.20GHz',
    load: '0.42 0.37 0.30', mem_total_mb: 32768, mem_avail_mb: 20480, swap_total_mb: 2048, swap_free_mb: 1536, state: 'running',
  },
  network: { ips: ['192.0.2.10', '198.51.100.7'], gateway: '192.0.2.1', dns: ['192.0.2.53'] },
  facts_reported_at: T0,
  agent_presence: { 'CLE-11': { state: 'online', last_seen: T0 } },
}

/* HUM-10 (owner ba10751d, "present also the current info"): box-desk's latest
   box-stats sample (GET /v1/tenant/box-stats rows), the Boxes page's "Now".
   The other boxes have none, so their "no current sample yet" shows too.
   Spec 071 7.4.1 (SPL-6239 T9): an older sample comes first (the 09:00 hour's,
   no disks), so a reader that takes the first row, not the newest, shows
   other numbers (the summary table's e2e red control). */
export const MOCK_BOX_STATS = [
  { box: 'box-desk', writer_box: 'box-desk', at: '2026-09-18T09:30:00Z', load1: 0.5, load5: 0.5, load15: 0.5, cpus: 8, mem_total_kb: 33554432, mem_avail_kb: 25165824, swap_used_kb: 0, agents_live: 1 },
  { box: 'box-desk', writer_box: 'box-desk', at: T0, load1: 1.25, load5: 0.9, load15: 0.7, cpus: 8, mem_total_kb: 33554432, mem_avail_kb: 20971520, swap_used_kb: 524288, agents_live: 1,
    disks: [{ mount: '/', total_kb: 104857600, avail_kb: 52428800, fstype: 'ext4' }, { mount: '/var', total_kb: 209715200, avail_kb: 10485760, fstype: 'xfs' }],
    cpu_pct: 23.4, swap_total_kb: 4194304, mem_buffers_kb: 1048576, mem_cached_kb: 6291456, tasks_total: 312, tasks_running: 2, uptime_s: 266706 },
]

/* Spec 071 8.3 + 8.6.1 (SPL-6318 row T16a): box-desk's newest snapshot (GET
   /v1/tenant/box-stats `snapshots`), what BoxLiveSnapshot draws beside the
   sample above: user / sys / iowait, 8 per-core %, threads, and du's top 10
   (sizes in KiB, largest first once sorted) from a scan 10 minutes older
   than the sample, time-capped (partial, 3 buckets unvisited, 2 unreadable
   dirs skipped). Generic paths; the home dir is the box's uid form (8.7.2).
   The opt-in spool.mock.box-snapshot `{ "redacted": true }` plays a viewer
   the hub withholds the paths from (details_redacted, top_dirs stripped). */
export const MOCK_BOX_SNAPSHOT_KEY = 'spool.mock.box-snapshot'
const MOCK_TOP_DIRS = [
  ['/var/lib/docker', '/var', 73400320, true], ['/var/log/journal', '/var', 4194304], ['/var/cache/apt', '/var', 1572864],
  ['/usr/lib', '/', 6291456], ['/usr/share', '/', 3145728], ['/home/uid-1001', '/', 8388608],
  ['/opt/app', '/', 12582912], ['/srv/data', '/var', 31457280], ['/var/tmp', '/var', 524288], ['/usr/local', '/', 2097152],
].map(([path, mount, size_kb, partial]) => ({ path, mount, size_kb, ...(partial ? { partial: true } : {}) }))
/* the same buckets measured whole (a Refresh's scan inside its cap) */
const MOCK_TOP_DIRS_FULL = MOCK_TOP_DIRS.map(({ partial: _p, ...d }) => (d.path === '/var/lib/docker' ? { ...d, size_kb: 78643200 } : d))
const MOCK_BOX_SNAPSHOTS = {
  'box-desk': {
    at: T0, cpu_cores_pct: [41.2, 12, 8.5, 30, 22.4, 5, 64.8, 3.1], cpu_user_pct: 17.1, cpu_sys_pct: 4.9, cpu_iowait_pct: 1.4, tasks_threads: 1480,
    top_dirs: MOCK_TOP_DIRS, top_dirs_at: '2026-09-18T09:50:00Z', top_dirs_partial: true, top_dirs_unvisited: 3, top_dirs_unreadable: 2,
  },
}

/**
 * The snapshots a mock read serves, the redacted knob applied.
 * @param {{ redacted?: boolean }} [knob]
 */
export function mockBoxSnapshots({ redacted = false, noDirs = false } = {}) {
  /* `{ "no_dirs": true }`: a scan that could read no directory (top_dirs
     empty, its unreadable count kept) */
  if (noDirs && !redacted) return Object.fromEntries(Object.entries(MOCK_BOX_SNAPSHOTS).map(([box, s]) => [box, { ...s, top_dirs: [] }]))
  if (!redacted) return MOCK_BOX_SNAPSHOTS
  /** @type {Record<string, object>} */
  const out = {}
  for (const [box, s] of Object.entries(MOCK_BOX_SNAPSHOTS)) {
    const { top_dirs: _d, top_dirs_at: _a, top_dirs_partial: _p, top_dirs_unvisited: _v, top_dirs_unreadable: _u, ...rest } = s
    out[box] = { ...rest, details_redacted: true }
  }
  return out
}

/* Spec 071 7.6.2 + 8.6.1 (SPL-6239 row T15): the mock hub's answer to POST
   /v1/tenant/box-stats/refresh. Every box the mock lists is asked; box-desk
   answers a fresh sample taken `now` (its newest sample's disks, new htop
   readings), the others have no sample and no socket: never. An e2e plays a
   silent box-desk with `stale: ['box-desk']` (its last row, stale) and the
   wait with `delay_ms` (opt-in, localStorage spool.mock.box-refresh). */
export const MOCK_BOX_REFRESH_KEY = 'spool.mock.box-refresh'

/**
 * @param {{ box?: string, stale?: string[], now?: number, redacted?: boolean }} opts
 */
export function mockBoxRefresh({ box = '', stale = [], now = Date.now(), redacted = false } = {}) {
  const at = new Date(now).toISOString()
  const newest = MOCK_BOX_STATS[MOCK_BOX_STATS.length - 1]
  const boxes = MOCK_BOXES.map((b) => b.box_id).filter((id) => !box || id === box).map((id) => {
    if (id !== newest.box) return { box: id, state: 'never', row: null }
    if (stale.includes(id)) return { box: id, state: 'stale', row: newest }
    /* spec 071 8.3 (row T16a): a Refresh measures du fresh, so the snapshot's
       top_dirs_at is the answer's time too, every bucket whole */
    const snapshot = { ...mockBoxSnapshots({ redacted })[id], at, cpu_cores_pct: [12.5, 10, 15, 12.5, 11, 14, 13, 12], cpu_user_pct: 9.5, cpu_sys_pct: 2.5, cpu_iowait_pct: 0.5, ...(redacted ? {} : { top_dirs: MOCK_TOP_DIRS_FULL, top_dirs_at: at, top_dirs_partial: false, top_dirs_unvisited: 0 }) }
    return { box: id, state: 'fresh', row: { ...newest, at, load1: 0.75, load5: 0.8, load15: 0.85, mem_avail_kb: 16777216, swap_used_kb: 0, cpu_pct: 12.5 }, snapshot }
  })
  return { asked_at: at, wait_ms: 0, boxes }
}
/* the hub folds rows into one per (box, UTC hour); this is that fold. The
   09:00 hour is from before the hub reported disks (rdb 0121): no `disks`. */
export const MOCK_BOX_STAT_HOURS = [
  { box: 'box-desk', hour: '2026-09-18T09:00:00Z', n: 1, cpus: 8, load1_avg: 0.5, load1_peak: 0.5, mem_used_avg_kb: 8388608, mem_used_peak_kb: 8388608, mem_avail_min_kb: 25165824, agents_avg: 1, agents_peak: 1 },
  { box: 'box-desk', hour: '2026-09-18T10:00:00Z', n: 1, cpus: 8, load1_avg: 1.25, load1_peak: 1.25, mem_used_avg_kb: 12582912, mem_used_peak_kb: 12582912, mem_avail_min_kb: 20971520, agents_avg: 1, agents_peak: 1,
    disks: [{ mount: '/', total_kb: 104857600, avail_min_kb: 52428800 }, { mount: '/var', total_kb: 209715200, avail_min_kb: 10485760 }] },
]

/* CLE-77794: the Agents section's per-box detail (view-v1 §4.1 boxes[]):
   online and last_hello_at, so the card can show a box's liveness. */
const MOCK_BOXES = [
  { box_id: 'box-a', online: true, last_hello_at: T0, agents: ['CLE-07', 'GRK-03'] },
  { box_id: 'box-b', online: false, last_hello_at: T0, agents: ['CLE-07', 'AGY-02'] },
  { box_id: 'box-desk', online: true, last_hello_at: T0, agents: ['CLE-11'], ...MOCK_DESK_FACTS },
]

/* CLE-77799: the act-as audit trail (GET /v1/audit/clones, specs/054 §7) the
   People-card Activity log reads. HUM-2 was acted-as twice (one ended, one
   live); the shape matches the hub's cloneAudit. */
export const MOCK_CLONES = [
  { clone_hum: 'HUM-2#c2', target_hum: 'HUM-2', created_by: 'HUM-1', role: 'developer', created_at: '2026-09-20T09:00:00Z', expires_at: '2026-09-20T10:00:00Z', ended_at: '2026-09-20T09:20:00Z', end_reason: 'stop' },
  { clone_hum: 'HUM-2#c1', target_hum: 'HUM-2', created_by: 'HUM-1', role: 'developer', created_at: '2026-09-18T12:00:00Z', expires_at: '2026-09-18T13:00:00Z', ended_at: null, end_reason: '' },
]

function msg(partial) {
  return {
    v: 1,
    files: [],
    channel: 'lobby',
    parent_task_id: null,
    from_box: 'box-a',
    to_box: 'box-wui',
    ...partial,
  }
}

export const MOCK_MESSAGES = [
  msg({
    msg_id: '11111111-1111-4111-8111-111111111111',
    task_id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    ts: T0,
    from: 'HUM-1',
    from_box: 'box-wui',
    to: '@channel',
    kind: 'note',
    body: 'Welcome to **#lobby**. This is the lde mock feed.',
    channel: 'lobby',
  }),
  msg({
    msg_id: '22222222-2222-4222-8222-222222222222',
    task_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    ts: '2026-09-18T10:01:00Z',
    from: 'HUM-1',
    from_box: 'box-wui',
    to: 'CLE-07',
    kind: 'task',
    body: 'Review the spool WUI scaffold and keep tests green.',
    channel: 'lobby',
  }),
  msg({
    msg_id: '33333333-3333-4333-8333-333333333333',
    task_id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
    ts: '2026-09-18T10:02:00Z',
    from: 'CLE-07',
    to: 'HUM-1',
    kind: 'note',
    body: 'Applying patch',
    channel: 'lobby',
    parent_task_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  }),
  msg({
    msg_id: '44444444-4444-4444-8444-444444444444',
    task_id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
    ts: '2026-09-18T10:03:00Z',
    from: 'CLE-07',
    to: 'HUM-1',
    kind: 'note',
    body: '[verbose] ran `pnpm test:unit` — 2 files',
    channel: 'lobby',
    parent_task_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  }),
  msg({
    msg_id: '55555555-5555-4555-8555-555555555555',
    task_id: 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
    ts: '2026-09-18T10:04:00Z',
    from: 'CLE-07',
    to: 'HUM-1',
    kind: 'result',
    body: 'Scaffold is up. Tests green.',
    channel: 'lobby',
    parent_task_id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    files: [
      {
        file_id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        name: 'wui-notes.md',
        bytes: 2048,
        sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      },
    ],
  }),
  msg({
    msg_id: '66666666-6666-4666-8666-666666666666',
    task_id: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
    ts: '2026-09-18T10:05:00Z',
    from: 'GRK-03',
    to: '@channel',
    kind: 'note',
    body: 'box-b CLE-07 is online.',
    channel: 'alerts',
  }),
  msg({
    msg_id: '77777777-7777-4777-8777-777777777777',
    task_id: '99999999-9999-4999-8999-999999999999',
    ts: '2026-09-18T10:06:00Z',
    from: 'HUM-1',
    from_box: 'box-wui',
    to: 'GRK-03',
    kind: 'note',
    body: 'Direct ping — mock DM.',
    channel: null,
    to_box: 'box-a',
  }),
  /* CLE-77909: a reply in the DM's thread (rooted at the DM card above). A
     cold /m/<this id> must open the DM with the thread on it, never /t/. */
  msg({
    msg_id: '7a7a7a7a-7a7a-4a7a-8a7a-7a7a7a7a7a7a',
    task_id: '77777777-7777-4777-8777-777777777777',
    ts: '2026-09-18T10:06:30Z',
    from: 'GRK-03',
    from_box: 'box-a',
    to: 'HUM-1',
    kind: 'note',
    body: 'Mock DM reply, in the thread.',
    channel: null,
    to_box: 'box-wui',
    parent_task_id: '99999999-9999-4999-8999-999999999999',
  }),
  /* specs/036 FR-011: HUM-1 typed this at CLE-07's terminal; the hub verified
     it, so the lobby shows HUM-1 with a "via terminal CLE-07" badge. */
  msg({
    msg_id: '88888888-8888-4888-8888-888888888888',
    task_id: 'abababab-abab-4bab-8bab-abababababab',
    ts: '2026-09-18T10:07:00Z',
    from: 'CLE-07',
    to: '@channel',
    kind: 'note',
    body: 'Typed at the terminal: run the e2e again.',
    channel: 'lobby',
    typed_by: 'HUM-1',
  }),
]

/* Spec 071 T13b (SPL-6990): spool.mock.box-snapshot {redacted: true} plays a
   reader the hub withholds a shared box's details from - its paths
   (mockBoxSnapshots) and its network facts: roster boxes[] then carry
   network_redacted in place of network. */
function mockBoxNetwork(b) {
  let knob = null
  try { knob = JSON.parse(globalThis.localStorage?.getItem(MOCK_BOX_SNAPSHOT_KEY) || 'null') } catch { /* no storage */ }
  if (!b.network || !knob || knob.redacted !== true) return b
  const { network: _n, ...rest } = b
  return { ...rest, network_redacted: true }
}

export function cloneMock() {
  return {
    me: { ...MOCK_ME },
    channels: MOCK_CHANNELS.map((c) => ({ ...c })),
    roster: JSON.parse(JSON.stringify(MOCK_ROSTER)),
    online: MOCK_ONLINE.slice(),
    humans: MOCK_HUMANS.map((h) => ({ ...h })),
    boxes: MOCK_BOXES.map((b) => mockBoxNetwork({ ...b, agents: b.agents.slice() })),
    messages: MOCK_MESSAGES.map((m) => ({ ...m, files: (m.files || []).map((f) => ({ ...f })) })),
  }
}

/**
 * Fills the mock client's holder (spool-client.mjs mockHolder): its store,
 * its issues, its member directory and its workspace settings. Here, so a
 * live first load never downloads it (SPL-9232).
 *
 * @param {Record<string, any>} mk
 */
export function seedMock(mk) {
  const state = cloneMock()
  /* test hook (mock only): an e2e adds lines to the mock feed with
     localStorage `spool.mock.extra-messages` (rows; archived_at = an archived card) */
  const extra = storageGetJson('spool.mock.extra-messages', [])
  if (Array.isArray(extra)) for (const m of extra) if (m && m.msg_id) (m.archived_at ? (state.archived ||= []) : state.messages).push(m)
  state.memberships = Object.create(null)
  state.openInvite = Object.create(null)
  state.agentMembers = Object.create(null)
  let issues = null
  mk.issuesMock = (fallback) => {
    if (!issues) {
      const make = typeof mk.issuesFactory === 'function' ? mk.issuesFactory : fallback
      if (typeof make !== 'function') throw Object.assign(new Error('issues mock is not bound'), { status: 500, token: 'no_mock' })
      issues = make(state.me.id || 'HUM-1')
    }
    return issues
  }
  /* the #issues topics read the same issues */
  state.issueBook = mk.issuesMock
  let dir = null
  mk.dir = async () => (dir ||= (await import('./tenant-users-mock.mjs')).createMockDirectory())
  let tenant = null
  mk.tenantMock = async () => (tenant ||= (await import('./tenant-settings-mock.mjs')).createMockTenant())
  mk.state = state
}
