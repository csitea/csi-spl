// Spec 153 3.2 (build row B4, SPL-3215): Monitoring -> Lanes, the util under
// the page (src/utils/monitoring-lanes.mjs): the hub body as a view in the
// hub's order, the row's links, the 60 s poll on a fake clock (C18), the
// locale keys (C19), the mock's 403, and the page's chunk rules (C20: its own
// chunk, no :style, no page meta).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  LANES_MOCK_KEY,
  LANES_MOCK_OPERATOR_KEY,
  LANES_MOCK_TOPIC,
  LANES_POLL_MS,
  fleetLanesOf,
  laneIssueRef,
  laneName,
  laneTopicRef,
  lanesShouldFetch,
  lanesStaleLevel,
  minutesAgo,
  mockFleetLanes,
  startLanesPoll,
} from '../../src/utils/monitoring-lanes.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const OP = { [LANES_MOCK_OPERATOR_KEY]: '1' }
const UUID = '5e7b15c9-2995-427d-8b05-659762fbb9d8'

describe('the fleet-lanes body as a view', () => {
  it('keeps the hub order and its fields; drops a row without an agent and an issue without a key', () => {
    const v = fleetLanesOf({ as_of: '2026-10-24T10:00:00Z', fleet: 'main', lanes: [
      { agent_id: 'c-002', agent_box: 'box-a', vendor: 'claude', scope: 's', topic_id: UUID, topic_title: 'T',
        issues: [{ key: 'SPL-1', status: 'wip' }, { status: 'done' }, null], updated_at: '2026-10-24T09:58:00Z', age_s: 120, last_active: '2026-10-24T09:59:00Z' },
      { agent_box: 'box-a' },
      { agent_id: 'c-001', agent_box: 'box-b', age_s: -5 },
    ] })
    assert.equal(v.asOf, '2026-10-24T10:00:00Z')
    assert.deepEqual(v.lanes.map((l) => l.agentId), ['c-002', 'c-001'], 'the hub order (newest write first), never re-sorted')
    assert.deepEqual(v.lanes[0].issues, [{ key: 'SPL-1', status: 'wip', priority: 0, review: false }], 'no prio sent: 0, none')
    assert.equal(v.lanes[1].ageS, 0, 'a junk age is 0, never negative')
    assert.deepEqual(v.lanes[1].issues, [])
    assert.deepEqual(fleetLanesOf(null), { asOf: '', fleet: '', lanes: [], boxes: [] })
  })
  it('spec 153 3.8 (C43): every row keeps its workspace, the name else the id', () => {
    const v = fleetLanesOf({ lanes: [{ agent_id: 'c-002', workspace: 'w1', workspace_name: 'W one' }, { agent_id: 'c-003', workspace: 'w2' }] })
    assert.deepEqual(v.lanes.map((l) => [l.workspace, l.workspaceName]), [['w1', 'W one'], ['w2', 'w2']])
  })
  it('spec 153 3.11 (C51): a role seat says so in its topic and issue cells, never a dash', () => {
    const v = fleetLanesOf({ lanes: [{ agent_id: 'c-001', role_seat: true }, { agent_id: 'c-461' }, { agent_id: 'c-462', role_seat: 'yes' }] })
    assert.deepEqual(v.lanes.map((l) => l.roleSeat), [true, false, false], 'only a JSON true is a role seat')
    const page = read('src/pages/monitoring/lanes/index.vue')
    const cells = [...page.matchAll(/v-(?:else-)?if="([^"]*l\.roleSeat[^"]*)"[^>]*data-test="lanes-role-seat">\{\{ t\('monitoring\.lanes\.role_seat'\) \}\}/g)].map((m) => m[1])
    assert.deepEqual(cells, ['l.roleSeat', 'l.issues.length === 0 && l.roleSeat'], 'the topic cell and the issues cell')
  })
  it('spec 153 3.38 (C51b, SPL-7129): a role seat with its own discussion links it; one with none still reads no link', () => {
    const d = '7eb7ac4f-5fba-43cc-b8c9-75f4e6223dbe'
    const v = fleetLanesOf({ lanes: [
      { agent_id: 'c-002', agent_box: 'box-a', role_seat: true, topic_id: d, topic_title: 'Role seat c-002@box-a - master dispatcher' },
      { agent_id: 'c-003', agent_box: 'box-a', role_seat: true, topic_id: 'unknown' },
    ] })
    assert.deepEqual(laneTopicRef(v.lanes[0], 't1'), { kind: 'topic', workspace_id: 't1', ref: d }, 'the seat links its discussion')
    assert.equal(v.lanes[0].roleSeat, true, 'and stays a role seat')
    assert.equal(laneTopicRef(v.lanes[1], 't1'), null, 'unknown is no link')
  })
  it('spec 153 3.12 (C57): a row keeps its origin issue; none is null, never a guess', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: 'c-002', origin_issue: { key: 'SPL-4420', status: 'wip' } },
      { agent_id: 'c-003', origin_issue: { key: 'OPS-7' } },
      { agent_id: 'c-004' },
      { agent_id: 'c-005', origin_issue: { status: 'wip' } },
      { agent_id: 'c-006', issues: [{ key: 'SPL-1', status: 'wip' }] },
    ] })
    assert.deepEqual(v.lanes.map((l) => l.originIssue), [{ key: 'SPL-4420', status: 'wip' }, { key: 'OPS-7', status: '' }, null, null, null])
    assert.deepEqual(laneIssueRef(v.lanes[0].originIssue, v.lanes[0], 't1'), { kind: 'issue', workspace_id: 't1', ref: 'SPL-4420' }, 'an origin of this workspace links')
    assert.equal(laneIssueRef(v.lanes[1].originIssue, v.lanes[1], 't1'), null, 'a key with no status is text')
    const page = read('src/pages/monitoring/lanes/index.vue')
    assert.match(page, /issueTo\(l\.originIssue, l\)/, 'the cell links through the one issue-link rule (laneIssueRef, SPL-4798)')
    assert.match(page, /t\(COLUMN_NAMES|col_origin_issue/, 'the header is a translation key')
  })
  it('names the agent id@box', () => {
    assert.equal(laneName({ agentId: 'c-002', box: 'box-a' }), 'c-002@box-a')
    assert.equal(laneName({ agentId: 'c-002', box: '' }), 'c-002')
  })
})

describe('the row links (C17, 3.3)', () => {
  it('a titled topic of this workspace links /t/<uuid> (laneTopicRef, SPL-4798)', () => {
    assert.deepEqual(laneTopicRef({ topicId: UUID, topicTitle: 'T' }, 't1'), { kind: 'topic', workspace_id: 't1', ref: UUID })
  })
  it('CONTROL: an untitled topic of this workspace, an 8-hex short id or none links nothing', () => {
    assert.equal(laneTopicRef({ topicId: UUID, topicTitle: '' }, 't1'), null)
    assert.equal(laneTopicRef({ topicId: '5e7b15c9', topicTitle: 'T' }, 't1'), null)
    assert.equal(laneTopicRef({ topicId: '', topicTitle: '' }, 't1'), null)
  })
  it('an issue with a status links in this workspace; one without (a foreign key, same workspace) or a bad key does not', () => {
    assert.deepEqual(laneIssueRef({ key: 'SPL-3215', status: 'wip' }, {}, 't1'), { kind: 'issue', workspace_id: 't1', ref: 'SPL-3215' })
    assert.equal(laneIssueRef({ key: 'ACME-7', status: '' }, {}, 't1'), null)
    assert.equal(laneIssueRef({ key: 'spl 1', status: 'wip' }, {}, 't1'), null)
  })
  it('minutes ago against the answer time; none is null', () => {
    assert.equal(minutesAgo('2026-10-24T09:55:30Z', '2026-10-24T10:00:00Z'), 4)
    assert.equal(minutesAgo('', '2026-10-24T10:00:00Z'), null)
    assert.equal(minutesAgo('2026-10-24T09:55:30Z', ''), null)
  })
  it('the stale marks: amber after 90 s, red after 180 s (1.5x and 3x the minute)', () => {
    assert.equal(lanesStaleLevel(0), 'ok')
    assert.equal(lanesStaleLevel(90), 'ok')
    assert.equal(lanesStaleLevel(91), 'amber')
    assert.equal(lanesStaleLevel(181), 'red')
    assert.equal(lanesStaleLevel(NaN), 'red')
  })
})

describe('the poll (C18, decision P4)', () => {
  /** a fake clock and timer: advance(ms) fires the interval at each multiple of its period */
  function fake() {
    let t = 1_000_000
    let timer = null
    const c = {
      vis: 'visible',
      calls: [],
      now: () => t,
      setTimer: (fn, ms) => { timer = { fn, ms, next: t + ms }; return timer },
      clearTimer: () => { timer = null },
      advance(ms) {
        const end = t + ms
        while (timer && timer.next <= end) { t = timer.next; timer.next += timer.ms; timer.fn() }
        t = end
      },
    }
    c.start = () => startLanesPoll({ load: () => c.calls.push(t), visibility: () => c.vis, now: c.now, setTimer: c.setTimer, clearTimer: c.clearTimer })
    c.at = () => c.calls.map((x) => (x - 1_000_000) / 1000)
    return c
  }
  it('the minute is 60 s', () => assert.equal(LANES_POLL_MS, 60000))
  it('fetches at 0 s and 60 s, not at 30 s', () => {
    const c = fake()
    c.start()
    c.advance(30_000)
    assert.deepEqual(c.at(), [0], 'nothing at 30 s')
    c.advance(30_000)
    assert.deepEqual(c.at(), [0, 60])
    c.advance(60_000)
    assert.deepEqual(c.at(), [0, 60, 120])
  })
  it('none while hidden; shown again it catches up at once', () => {
    const c = fake()
    const p = c.start()
    c.vis = 'hidden'
    c.advance(180_000)
    assert.deepEqual(c.at(), [0], 'no call while the browser tab is hidden')
    c.advance(10_000)
    c.vis = 'visible'
    p.wake()
    assert.deepEqual(c.at(), [0, 190], 'the visibility hook catches up')
    p.wake()
    assert.deepEqual(c.at(), [0, 190], 'a second wake within the minute makes no call')
    c.advance(60_000)
    assert.deepEqual(c.at(), [0, 190, 250], 'the minute restarts at the catch-up')
  })
  it('CONTROL: a hidden tab at mount makes no call at all', () => {
    const c = fake()
    c.vis = 'hidden'
    c.start()
    c.advance(120_000)
    assert.deepEqual(c.at(), [])
  })
  it('Refresh fetches now and the minute counts from there; stop ends it', () => {
    const c = fake()
    const p = c.start()
    c.advance(20_000)
    p.refresh()
    c.advance(40_000)
    assert.deepEqual(c.at(), [0, 20], 'no call at 60 s: the minute counts from the refresh')
    c.advance(20_000)
    assert.deepEqual(c.at(), [0, 20, 80])
    p.stop()
    c.advance(300_000)
    assert.deepEqual(c.at(), [0, 20, 80])
  })
  it('never after a 403', () => {
    assert.equal(lanesShouldFetch({ visibilityState: 'visible', lastAt: 0, now: 1, forbidden: true }), false)
    assert.equal(lanesShouldFetch({ visibilityState: 'visible', lastAt: 0, now: 1 }), true)
  })
})

describe('the mock', () => {
  it('403 operator.workspaces unless the operator admin opted in', () => {
    assert.throws(() => mockFleetLanes(store({})), (e) => e.status === 403 && e.permission === 'operator.workspaces')
  })
  it('one copy (r15-01): the 403 is monitoring-tokens.mjs mockForbidden, which this file imports', () => {
    const lanes = read('src/utils/monitoring-lanes.mjs')
    assert.doesNotMatch(lanes, /^function mockForbidden\(/m, 'monitoring-lanes.mjs defines no mockForbidden of its own')
    assert.match(lanes, /^import \{[^}]*\bmockForbidden\b[^}]*\} from '\.\/monitoring-tokens\.mjs'$/m)
    assert.equal((read('src/utils/monitoring-tokens.mjs').match(/^export function mockForbidden\(/gm) || []).length, 1)
    assert.throws(() => mockFleetLanes(store({})), (e) => e.token === 'forbidden' && e.message === 'only an admin of the operator workspace reads the fleet')
  })
  it('three lanes: a linked topic with issues, a foreign topic, none', () => {
    const v = fleetLanesOf(mockFleetLanes(store(OP), new Date('2026-10-24T10:00:00Z')))
    assert.equal(v.lanes.length, 3)
    assert.ok(v.lanes.every((l) => l.workspaceName), 'every mock row names its workspace')
    assert.deepEqual(laneTopicRef(v.lanes[0], 'mock'), { kind: 'topic', workspace_id: 'mock', ref: LANES_MOCK_TOPIC })
    assert.deepEqual(laneTopicRef(v.lanes[1], 'mock'), { kind: 'topic', workspace_id: 'w2', ref: v.lanes[1].topicId }, 'a foreign topic names its own workspace (3.19)')
    assert.equal(v.lanes[2].topicId, '')
    assert.deepEqual(fleetLanesOf(mockFleetLanes(store({ ...OP, [LANES_MOCK_KEY]: 'empty' }))).lanes, [])
  })
})

describe('locale keys (C19) and the chunk rules (C20)', () => {
  const page = read('src/pages/monitoring/lanes/index.vue')
  it('every key the page renders is in all 19 locales', () => {
    const keys = [...new Set([...page.matchAll(/\bt\('([a-z_.]+)'/g)].map((m) => m[1]))]
    assert.ok(keys.includes('monitoring.lanes.empty') && keys.length >= 10, keys.join(','))
    const locales = ['bg', 'el', 'en', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']
    for (const loc of locales) {
      const cat = JSON.parse(read('i18n/locales/' + loc + '.json'))
      const get = (key) => key.split('.').reduce((o, k) => (o == null ? o : o[k]), cat)
      for (const key of [...keys, 'monitoring.tab.lanes']) assert.equal(typeof get(key), 'string', loc + ': ' + key)
      /* 3.2: the tab reuses the locale's Reporting word; "updated" is Tokens' own key */
      assert.equal(get('monitoring.tab.lanes'), get('reporting.tab.lanes'), loc)
      assert.match(get('monitoring.lanes.min_ago'), /\{n\}/, loc)
    }
  })
  it('the page binds no :style (CSP), sets no page meta, and polls through the visibility-guarded helper', () => {
    assert.doesNotMatch(page, /:style=|v-bind:style/)
    assert.doesNotMatch(page, /useHead|useSeoMeta|definePageMeta/)
    assert.match(page, /startLanesPoll\(/)
    assert.match(page, /visibilitychange/)
  })
  it('the client call is lazy: the mock and the live route', () => {
    const lazy = read('src/utils/spool-client-lazy.mjs')
    assert.match(lazy, /live\('\/v1\/operator\/fleet-lanes'\)/)
    /* 3.31: the mock reads the priorities set in it (the queue mode's order) */
    assert.match(lazy, /import\('\.\/monitoring-lanes\.mjs'\)\)\.mockFleetLanes\(undefined, undefined, /)
    assert.match(read('src/utils/spool-client.mjs'), /'getFleetLanes',/, 'the initial client carries the stub name only')
    /* nothing on the first screen imports the lanes util */
    for (const f of ['src/pages/monitoring.vue', 'src/utils/monitoring-tabs.mjs', 'src/utils/spool-client.mjs']) {
      assert.doesNotMatch(read(f), /monitoring-lanes/, f)
    }
  })
})

/* spec 153 3.9 (SPL-4206; owner HUM-10, t1 fb9b6e4b, msgs 78f2071b and
   470ae116): the agent card's tabs, Lanes first, each lane linking to its
   row on Monitoring -> Lanes. */
describe('the agent card tabs and the Lanes deep link', async () => {
  const { AGENT_CARD_TABS, agentCardTab, agentCardTabQuery } = await import('../../src/utils/agent-card-tabs.mjs')
  const { LANE_QUERY, agentLanes, laneDeepLink, readLanes } = await import('../../src/utils/monitoring-lanes.mjs')
  const card = read('src/pages/monitoring/agents/[id].vue')
  const lanesPage = read('src/pages/monitoring/lanes/index.vue')

  it('Lanes is the first tab and the default; ?tab= opens a known tab only', () => {
    assert.deepEqual(AGENT_CARD_TABS, ['lanes', 'details'])
    assert.equal(agentCardTab(undefined), 'lanes')
    assert.equal(agentCardTab('details'), 'details')
    assert.equal(agentCardTab(['details', 'lanes']), 'details')
    assert.equal(agentCardTab('nope'), 'lanes')
    assert.deepEqual(agentCardTabQuery({ x: '1', tab: 'details' }, 'lanes'), { x: '1' })
    assert.deepEqual(agentCardTabQuery({ x: '1' }, 'details'), { x: '1', tab: 'details' })
  })
  it('an agent lists its own lanes only: same id, same box when both name one', () => {
    const lanes = fleetLanesOf(mockFleetLanes(store(OP))).lanes
    assert.deepEqual(agentLanes(lanes, 'c-085', 'box-a').map(laneName), ['c-085@box-a'])
    assert.deepEqual(agentLanes(lanes, 'c-085', 'box-b'), [], 'another box is another agent')
    assert.deepEqual(agentLanes(lanes, 'CLE-07', 'box-a'), [], 'no lane, no row (never a guess)')
    assert.deepEqual(agentLanes([{ agentId: 'c-1', box: '' }], 'c-1', 'box-a').length, 1, 'a row without a box matches the id')
  })
  it('a lane links to its row on Monitoring -> Lanes (?lane=<id@box>)', () => {
    assert.equal(LANE_QUERY, 'lane')
    assert.deepEqual(laneDeepLink({ agentId: 'c-085', box: 'box-a' }), { path: '/monitoring/lanes', query: { lane: 'c-085@box-a' } })
    assert.match(card, /laneDeepLink\(l\)/)
    assert.match(lanesPage, /route\.query\[LANE_QUERY\]/)
    assert.match(lanesPage, /:data-selected="laneName\(l\) === selectedLane/)
    assert.match(lanesPage, /scrollIntoView/)
  })
  it('readLanes asks the fleet route, then (after its 403) the workspace route for good', async () => {
    const calls = []
    const api = { getFleetLanes: async (own) => { calls.push(own); if (!own) throw Object.assign(new Error('no'), { status: 403 }); return { lanes: [] } } }
    const s = { own: false, operatorVisible: false }
    await readLanes(api, s)
    await readLanes(api, s)
    assert.deepEqual(calls, [false, true, true])
    assert.equal(s.own, true)
    const op = { own: false, operatorVisible: true }
    await assert.rejects(readLanes(api, op), (e) => e.status === 403, 'the operator console showing: the 403 stands')
  })
  it('the card renders its tab keys and the reused lane keys in all 19 locales, and binds no :style', () => {
    const keys = [...new Set([...card.matchAll(/\bt\('([a-z_.]+)'/g)].map((m) => m[1]))]
    for (const k of ['agents.tab_lanes', 'agents.tab_details', 'agents.tabs_label', 'agents.lanes_none', 'monitoring.lanes.forbidden']) {
      assert.ok(card.includes(`'${k}'`), k)
      if (!keys.includes(k)) keys.push(k)
    }
    for (const loc of ['bg', 'el', 'en', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']) {
      const cat = JSON.parse(read('i18n/locales/' + loc + '.json'))
      const get = (key) => key.split('.').reduce((o, k) => (o == null ? o : o[k]), cat)
      for (const key of keys) assert.equal(typeof get(key), 'string', loc + ': ' + key)
      assert.equal(get('agents.tab_lanes'), get('monitoring.tab.lanes'), loc)
    }
    assert.doesNotMatch(card, /:style=|v-bind:style/)
  })
})
