// Spec 164 11.7 row D6 (SPL-10183; owner HUM-10, t1 5457039c msg 7fa8874d:
// "add the right click and pin to box for a discussion"): the menu items, the
// dialog's boxes, the client calls and the mock twin of the hub's refusals.
// The menus and the dialog in Chrome: tests/e2e/topic-box-pins.test.mjs.
//
// Red controls (each planted, seen red, reverted):
//   - setTopicBoxPins sends a body without box_pins -> "PUT carries box_pins"
//   - Unpin sends anything but []                   -> "Unpin sends []"
//   - the dialog reads GET /v1/pins with no token   -> "the upload token"
//   - no tenant.settings gate                       -> "only with tenant.settings"
//   - MessageMenu takes the items on a desktop only -> "phone and desktop alike"
// The badge (part 2, SPL-10223; in Chrome: tests/e2e/topic-box-pins-badge.test.mjs):
//   - needChannelBoxPins without its askedAt check -> "20 discussions, one read"
//   - a failed read not caught                     -> "a refused read"
//
// Run: node tests/unit/topic-box-pins.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { CHANNEL_PINS_MS, needChannelBoxPins, needTopicBoxPins } from '../../src/utils/box-pins-read.mjs'
import { channelBoxPins, noteBoxPins, topicBoxPins } from '../../src/utils/topic-box-pin-state.mjs'
import { normalizeTopicBoxPins, runsOnBoxes, sharesNoBox, topicBoxChoices, topicBoxPinsErrorKey, withBoxPinItems } from '../../src/utils/topic-box-pins.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'
import { parseFlowLine } from '../../src/utils/flow-fold.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'
import { mockSetTopicBoxPins, mockTopicBoxPins } from '../../src/utils/spool-client-mock.mjs'
import { createMockTenant } from '../../src/utils/tenant-settings-mock.mjs'

const src = (p) => readFileSync(new URL('../../src/' + p, import.meta.url), 'utf8')
const en = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8'))
const say = (key) => key.split('.').reduce((o, k) => o?.[k], en)
const ids = (list) => list.map((i) => i.id)
const refusal = (status, token) => (e) => e.status === status && e.token === token

describe('the menu items', () => {
  for (const touch of [false, true]) {
    it(`a ${touch ? 'phone sheet' : 'desktop menu'} has Pin to box… after Discussion loops, and Unpin only when pinned`, () => {
      const base = msgMenuItems({ touch, loops: true, topicArchive: true, topicDelete: true })
      const free = ids(withBoxPinItems(base, false))
      assert.equal(free[free.indexOf('topic-loops') + 1], 'topic-box-pins')
      assert.ok(!free.includes('topic-box-unpin'))
      const pinned = ids(withBoxPinItems(base, true))
      assert.equal(pinned[pinned.indexOf('topic-box-pins') + 1], 'topic-box-unpin')
      assert.equal(pinned.at(-1), 'delete-topic', 'Delete stays last')
    })
  }
  it('a Flow line gets them at the end, in words', () => {
    const items = withBoxPinItems([{ id: 'open' }, { id: 'copy' }], true)
    assert.deepEqual(ids(items), ['open', 'copy', 'topic-box-pins', 'topic-box-unpin'])
    assert.deepEqual(items.slice(2).map((i) => say(i.labelKey)), ['Pin to box…', 'Unpin'])
  })
  it('only with tenant.settings, never on the lobby task', () => {
    const code = src('composables/useTopicBoxPins.ts')
    assert.match(code, /const allowed = computed\(\(\) => Boolean\(taskId\) && taskId !== lobbyTask\.value && access\.can\('tenant\.settings'\)\)/)
    assert.match(code, /return allowed\.value && te\(PIN_READY_KEY\) \? withBoxPinItems/)
  })
  it('phone and desktop alike: both lazy menus take them, whatever the screen', () => {
    assert.match(src('components/MessageMenu.vue'), /const laneItems = computed\(\(\) => boxPins\.items\(/)
    assert.match(src('components/SearchRowMenu.vue'), /ai\.items\(boxPins\.items\(props\.items\)\)/)
  })
  it('a Flow line keeps the pins the hub sent, and says nothing when it sent none', () => {
    const line = { kind: 'reply', task_id: 't1', msg_id: 'm1', at: '2026-12-30T10:00:00Z' }
    assert.deepEqual(parseFlowLine({ ...line, box_pins: ['box-a'] }).box_pins, ['box-a'])
    assert.equal('box_pins' in parseFlowLine(line), false)
  })
})

describe('the dialog', () => {
  it('lists the workspace boxes, a pinned one that left it, and marks those outside the channel', () => {
    assert.deepEqual(topicBoxChoices(['box-a', 'box-b'], ['box-old'], ['box-a']), [
      { box: 'box-a', gone: false, outside: false },
      { box: 'box-b', gone: false, outside: true },
      { box: 'box-old', gone: true, outside: true },
    ])
    assert.ok(topicBoxChoices(['box-a'], [], []).every((c) => !c.outside), 'an unpinned channel excludes none')
  })
  it('knows when the two lists share no box', () => {
    assert.equal(sharesNoBox(['box-a'], ['box-b']), true)
    assert.equal(sharesNoBox(['box-a'], ['box-a', 'box-b']), false)
    assert.equal(sharesNoBox(['box-a'], []), false)
    assert.equal(sharesNoBox([], ['box-b']), false)
  })
  it('each refusal has its own line', () => {
    const lines = ['unknown_box', 'topic_box_outside_channel', 'forbidden', 'unknown_topic', 'other'].map((token) => say(topicBoxPinsErrorKey({ token })))
    assert.ok(lines.every((l) => typeof l === 'string' && l), JSON.stringify(lines))
    assert.equal(new Set(lines).size, 5)
    assert.equal(say(topicBoxPinsErrorKey(new Error('x'), true)), 'The boxes could not be loaded.')
  })
  it('reads the workspace pins with the upload token', () => {
    const code = src('components/TopicBoxPinsDialog.vue')
    assert.match(code, /api\.listPins\(await live\.freshUploadToken\(\)\)/)
    assert.doesNotMatch(code, /listPins\(\)/)
  })
})

describe('the client', () => {
  const calls = []
  const ctx = { mock: false, live: async (path, opts) => { calls.push({ path, ...opts }); return {} } }
  beforeEach(() => { calls.length = 0 })
  it('the first-load client has a stub for both calls', () => {
    for (const n of ['getTopicBoxPins', 'setTopicBoxPins']) assert.ok(src('utils/spool-client.mjs').includes(`'${n}',`), n)
  })
  it('GET reads /v1/topics/{id}/box-pins', async () => {
    await lazySpoolMethods.getTopicBoxPins(ctx, 't 1')
    assert.deepEqual(calls, [{ path: '/v1/topics/t%201/box-pins' }])
  })
  it('PUT carries box_pins, and [] clears it', async () => {
    await lazySpoolMethods.setTopicBoxPins(ctx, 't1', ['box-a'])
    await lazySpoolMethods.setTopicBoxPins(ctx, 't1', [])
    assert.deepEqual(calls.map((c) => [c.method, c.path, JSON.parse(c.body)]), [
      ['PUT', '/v1/topics/t1/box-pins', { box_pins: ['box-a'] }],
      ['PUT', '/v1/topics/t1/box-pins', { box_pins: [] }],
    ])
  })
  it('Unpin sends [] and opens no dialog', () => {
    const unpin = src('composables/useTopicBoxPins.ts').match(/async function unpin\(\) \{[\s\S]*?\n {2}\}/)[0]
    assert.match(unpin, /api\.setTopicBoxPins\(taskId, \[\]\)/)
    assert.doesNotMatch(unpin, /open\(/)
  })
})

describe("the mock keeps the hub's refusals", () => {
  let state, tenant
  beforeEach(() => {
    state = { messages: [{ task_id: 't1', channel: 'design' }, { task_id: 't2', channel: 'lobby' }] }
    tenant = createMockTenant()
  })
  const set = (id, boxes, me) => mockSetTopicBoxPins(state, id, boxes, tenant, me)
  it('stores a list, reads it back and clears it with []', () => {
    assert.deepEqual(set('t1', ['box-b', 'box-a', 'box-a']).box_pins, ['box-a', 'box-b'])
    assert.equal(mockTopicBoxPins(state, 't1', tenant).is_pinned, true)
    assert.deepEqual(normalizeTopicBoxPins(set('t1', [])), { channel: 'design', boxPins: [], channelPins: [] })
  })
  it('a discussion in a default channel may be pinned (QD1)', () => {
    assert.deepEqual(set('t2', ['box-a']).box_pins, ['box-a'])
  })
  it('refuses as the hub does, and stores nothing', () => {
    assert.throws(() => set('nope', ['box-a']), refusal(404, 'unknown_topic'))
    assert.throws(() => set('t1', ['box-a'], { permissions: ['notes.send'] }), refusal(403, 'forbidden'))
    assert.throws(() => set('t1', ['box-zz']), refusal(400, 'unknown_box'))
    tenant.setChannelBoxPins('design', ['box-b'])
    assert.throws(() => set('t1', ['box-a']), refusal(400, 'topic_box_outside_channel'))
    assert.deepEqual(mockTopicBoxPins(state, 't1', tenant).box_pins, [])
  })
  it('effective: the boxes in both lists, none when they share none', () => {
    set('t1', ['box-a', 'box-b'])
    tenant.setChannelBoxPins('design', ['box-b'])
    assert.deepEqual(mockTopicBoxPins(state, 't1', tenant).effective, ['box-b'])
    tenant.setChannelBoxPins('design', ['box-desk'])
    assert.deepEqual(mockTopicBoxPins(state, 't1', tenant).effective, [])
  })
})

describe('the badge (part 2)', () => {
  const asked = []
  const api = {
    getChannelBoxPins: async (ch) => { asked.push('channel ' + ch); return { channel: ch, box_pins: ['box-a'] } },
    getTopicBoxPins: async (id) => { asked.push('topic ' + id); return { task_id: id, channel: 'from-topic', box_pins: ['box-b'], channel_box_pins: ['box-a'] } },
  }
  const refused = { getChannelBoxPins: async () => { throw Object.assign(new Error('x'), { status: 404 }) }, getTopicBoxPins: async () => { throw Object.assign(new Error('x'), { status: 404 }) } }
  beforeEach(() => { asked.length = 0; topicBoxPins.clear(); channelBoxPins.clear() })

  it('20 discussions, one read of their channel, also after it answered', async () => {
    const t0 = 1_000_000
    await Promise.all(Array.from({ length: 20 }, () => needChannelBoxPins(api, 'twenty', t0)))
    await needChannelBoxPins(api, 'twenty', t0 + CHANNEL_PINS_MS - 1)
    assert.deepEqual(asked, ['channel twenty'])
    assert.deepEqual(channelBoxPins.get('twenty'), ['box-a'])
    await needChannelBoxPins(api, 'twenty', t0 + CHANNEL_PINS_MS)
    assert.equal(asked.length, 2, 'read again once it is old')
  })
  it('no channel (a direct message), no read', async () => {
    await needChannelBoxPins(api, '')
    assert.deepEqual(asked, [])
  })
  it('an open discussion is read only when no list told its pins, and brings its channel along', async () => {
    noteBoxPins(topicBoxPins, 'told', [])
    await needTopicBoxPins(api, 'told')
    assert.deepEqual(asked, [])
    await needTopicBoxPins(api, 'link')
    await needChannelBoxPins(api, 'from-topic')
    assert.deepEqual(asked, ['topic link'])
    assert.deepEqual([topicBoxPins.get('link'), channelBoxPins.get('from-topic')], [['box-b'], ['box-a']])
  })
  it('a save that lands during the read stands', async () => {
    const slow = { ...api, getTopicBoxPins: async (id) => { noteBoxPins(topicBoxPins, id, ['box-saved']); return api.getTopicBoxPins(id) } }
    await needTopicBoxPins(slow, 'racing')
    assert.deepEqual(topicBoxPins.get('racing'), ['box-saved'])
  })
  it('a refused read throws nothing and claims nothing', async () => {
    noteBoxPins(channelBoxPins, 'private', ['box-a'])
    await needChannelBoxPins(refused, 'private')
    await needTopicBoxPins(refused, 'gone')
    assert.deepEqual([channelBoxPins.get('private'), topicBoxPins.has('gone')], [['box-a'], false])
  })
  it('a row without box_pins (an older hub) says nothing', () => {
    noteBoxPins(topicBoxPins, 't1', ['box-a'])
    noteBoxPins(topicBoxPins, 't1', undefined)
    assert.deepEqual(topicBoxPins.get('t1'), ['box-a'])
  })
  it('names the boxes it runs on: its own, less those its channel leaves out', () => {
    assert.deepEqual(runsOnBoxes(['box-a', 'box-b'], []), ['box-a', 'box-b'])
    assert.deepEqual(runsOnBoxes(['box-a', 'box-b'], ['box-b', 'box-c']), ['box-b'])
  })
  it('its code is lazy: first-screen files name only the lazy component and the state', () => {
    for (const f of ['MessageCard', 'SideHitList', 'TopicPane', 'LiveTopicPane']) {
      const code = src(`components/${f}.vue`)
      assert.match(code, /<LazyTopicBoxPinsBadge /, f)
      assert.doesNotMatch(code, /<TopicBoxPinsBadge |box-pins-read|topic-box-pins\.mjs/, f)
    }
  })
})
