// SPL-7228 (owner HUM-10, t1 6731a275): a topic card's "Jump to lane": the
// lane a topic resolves to and the menu entry (utils/topic-lane.mjs).
// Run: node tests/unit/topic-lane.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { jumpLaneItem, laneOnTopic, topicLane, withJumpLane } from '../../src/utils/topic-lane.mjs'
import { fleetLanesOf, laneDeepLink, mockFleetLanes, LANES_MOCK_OPERATOR_KEY, LANES_MOCK_TOPIC } from '../../src/utils/monitoring-lanes.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'
import { firstScreenFiles, keysNamedBy, LOCALES_DIR } from '../../src/node/i18n/split-catalogue.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const TOPIC = '6731a275-4ea8-42d6-8db8-9d29255ce171'
const row = (o) => ({ agentId: 'c-1', box: 'box-a', state: 'live', topicId: '', discussion: '', ...o })

describe('topicLane', () => {
  it('matches the topic id, the discussion and the dispatch-<topic8> task, case-blind', () => {
    assert.equal(laneOnTopic(row({ topicId: TOPIC.toUpperCase() }), TOPIC), true)
    assert.equal(laneOnTopic(row({ discussion: TOPIC }), TOPIC), true)
    assert.equal(laneOnTopic(row({ topicId: 'dispatch-' + TOPIC.slice(0, 8) }), TOPIC), true)
    assert.equal(laneOnTopic(row({ topicId: '0b0c0d0e-1111-4222-8333-444455556666' }), TOPIC), false)
    assert.equal(laneOnTopic(row({}), ''), false)
  })

  it('picks the live lane first, else the first row with an agent, never a queued ask', () => {
    const ended = row({ agentId: 'c-2', state: 'ended', topicId: TOPIC })
    const live = row({ agentId: 'c-3', state: 'live', topicId: TOPIC })
    const queued = row({ agentId: '', askId: 'ask-1', state: 'queued', discussion: TOPIC })
    assert.equal(topicLane([ended, queued, live], TOPIC), live)
    assert.equal(topicLane([queued, ended], TOPIC), ended)
    assert.equal(topicLane([queued], TOPIC), null)
    assert.equal(topicLane([], TOPIC), null)
    assert.equal(topicLane(undefined, TOPIC), null)
  })

  it("the mock's lanes: the mock topic resolves to c-085@box-a, its deep link selects that row", () => {
    const store = { getItem: (k) => (k === LANES_MOCK_OPERATOR_KEY ? '1' : null) }
    const lanes = fleetLanesOf(mockFleetLanes(store)).lanes
    const lane = topicLane(lanes, LANES_MOCK_TOPIC)
    assert.ok(lane)
    assert.deepEqual(laneDeepLink(lane), { path: '/monitoring/lanes', query: { lane: 'c-085@box-a' } })
    assert.equal(topicLane(lanes, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'), null)
  })
})

describe('Jump to lane entry', () => {
  it('usable when ready, else disabled with the reason of its state', () => {
    assert.deepEqual(jumpLaneItem('ready'), { id: 'jump-lane', icon: 'activity', labelKey: 'feed.msg_menu.jump_lane' })
    assert.equal(jumpLaneItem('missing').disabled, true)
    assert.equal(jumpLaneItem('missing').hintKey, 'feed.msg_menu.no_lane')
    assert.equal(jumpLaneItem('hidden').hintKey, 'monitoring.lanes.forbidden')
    assert.equal(jumpLaneItem('error').hintKey, 'monitoring.lanes.error')
    assert.equal(jumpLaneItem('loading').hintKey, 'common.loading')
    assert.equal(jumpLaneItem('bogus').hintKey, 'common.loading')
  })

  it('right after Open (and Open parent section); none without a lookup', () => {
    const ids = (l) => l.map((i) => i.id)
    assert.deepEqual(ids(withJumpLane(msgMenuItems({}), 'ready')), ['open', 'jump-lane', 'copy'])
    assert.deepEqual(ids(withJumpLane(msgMenuItems({ parent: true }), 'missing')), ['open', 'parent', 'jump-lane', 'copy'])
    assert.deepEqual(ids(withJumpLane(msgMenuItems({}), '')), ['open', 'copy'])
    assert.deepEqual(ids(withJumpLane([{ id: 'copy' }], 'ready')), ['copy'])
  })

  it('every locale has the label, its own reason and the reused ones', () => {
    for (const l of ['en', 'bg', 'fi', 'sv', 'ru']) {
      const d = JSON.parse(readFileSync(join(WUI, `i18n/locales/${l}.json`), 'utf8'))
      const m = d.feed.msg_menu
      for (const v of [m.jump_lane, m.no_lane, d.common.loading, d.monitoring.lanes.forbidden, d.monitoring.lanes.error]) assert.ok(typeof v === 'string' && v.length > 0, l)
    }
  })

  it("its own words wait in the second catalogue: the first download is unchanged (ci_home_gzip_kb)", () => {
    const keep = keysNamedBy(firstScreenFiles(), JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8')))
    assert.equal(keep.has('feed.msg_menu.jump_lane'), false)
    assert.equal(keep.has('feed.msg_menu.no_lane'), false)
    const menu = readFileSync(join(WUI, 'src/components/MessageMenu.vue'), 'utf8')
    assert.match(menu, /te\(JUMP_LANE_KEY\)/, 'the menu lists it once the second catalogue is merged')
    assert.equal(/feed\.msg_menu\.(jump|no)_lane/.test(menu), false, 'the menu never names the keys (it would pull them into core)')
    const lookup = readFileSync(join(WUI, 'src/composables/useTopicLane.ts'), 'utf8')
    assert.equal(/monitoring-lanes|read-gates/.test(lookup.replace(/^\s*\*.*$/gm, '')), false, 'the lanes code loads in topic-lane.mjs only (its keys stay out of core)')
  })
})
