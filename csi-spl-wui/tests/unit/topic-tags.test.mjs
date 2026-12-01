// Spec 196 row T4 (SPL-6898): topic tags in the WUI, below the components.
// - utils/topic-tags.ts: the slug preview (the hub's NormalizeTopicTag), the
//   multi-tag AND route param (/tag/<a>,<b>, dedupe, cap 10), the +/✓ toggle,
//   the sidebar order by Message order, and who is OFFERED the editor
//   (author incl. typed_by, tenant owner, admin in ANY of me.roles; never a DM);
// - the mock client's AND filter and tag writes (spool-client-mock.mjs), and
//   the live client's `tag=` query and row tags (spool-client.mjs);
// - stores/topic-tags.ts: counts and the /tag/<a>,<b> list kept live by
//   `topic_tags` frames (every active tag kept, one missing dropped);
// - the WS frame and the /tag/ route's tab and chat kind.
//
// Run: node --test tests/unit/topic-tags.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTs } from './lib/load-ts.mjs'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { mockAddTopicTag, mockListTopicTags, mockListTopics, mockRemoveTopicTag } from '../../src/utils/spool-client-mock.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { FRAMES } from '../../src/utils/live-ws.mjs'
import { tabForPath } from '../../src/utils/sidebar-tabs.mjs'
import { chatKind } from '../../src/utils/section-strip.mjs'

const tt = await importTs('src/utils/topic-tags.ts')
const tick = () => new Promise((r) => setTimeout(r, 0))

describe('normalizeTopicTag: the slug the hub stores (spec 196 2.3)', () => {
  it('lowercase, # stripped, spaces and dashes one -', () => {
    assert.equal(tt.normalizeTopicTag('  ##Release  Notes '), 'release-notes')
    assert.equal(tt.normalizeTopicTag('a -- b'), 'a-b')
    assert.equal(tt.normalizeTopicTag('-q4.plan_x-'), 'q4.plan_x')
  })
  it('NFC: a decomposed e + U+0301 is the composed é; Cyrillic, Hebrew, Turkish İ', () => {
    assert.equal(tt.normalizeTopicTag('Café'), 'café')
    assert.equal(tt.normalizeTopicTag('Счета'), 'счета')
    assert.equal(tt.normalizeTopicTag('חשבון'), 'חשבון')
    assert.equal(tt.normalizeTopicTag('İzmir'), 'izmir')
    assert.equal(tt.normalizeTopicTag('ılık'), 'ılık')
  })
  it('lower case and spaces as Go (hub topic_tags_test.go): İ is i, Σ is σ everywhere, U+0085 space, U+FEFF not', () => {
    assert.equal(tt.normalizeTopicTag('İstanbul'), 'istanbul')
    assert.equal(tt.normalizeTopicTag('ΟΔΟΣ'), 'οδοσ')
    assert.equal(tt.normalizeTopicTag('a\u0085b\u0085'), 'a-b')
    assert.equal(tt.normalizeTopicTag('\uFEFFa'), '')
  })
  it('refuses a comma, a slash, quotes, brackets, a bare dash, empty and 41 runes', () => {
    for (const bad of ['a,b', 'a/b', '"a"', '<a>', '-', '.', '', '#', 'a'.repeat(41), '́a']) {
      assert.equal(tt.normalizeTopicTag(bad), '', JSON.stringify(bad))
    }
    assert.equal(tt.normalizeTopicTag('a'.repeat(40)), 'a'.repeat(40))
  })
})

describe('parseTagSlugsParam / formatTagSlugsParam / toggleTagSlug: the AND route, cap 10', () => {
  it('splits on ",", decodes, normalizes, dedupes in URL order', () => {
    assert.deepEqual(tt.parseTagSlugsParam('Billing,q4-plan,billing,,%23Q4-PLAN'), ['billing', 'q4-plan'])
    assert.deepEqual(tt.parseTagSlugsParam(['a,b', 'c']), ['a', 'b', 'c'])
    assert.deepEqual(tt.parseTagSlugsParam(undefined), [])
    assert.deepEqual(tt.parseTagSlugsParam('caf%C3%A9'), ['café'])
  })
  it('caps at 10 distinct tags', () => {
    const twelve = Array.from({ length: 12 }, (_, i) => `t${i}`).join(',')
    assert.equal(tt.parseTagSlugsParam(twelve).length, 10)
    assert.deepEqual(tt.parseTagSlugsParam(twelve).slice(-1), ['t9'])
  })
  it('formats with encoded slugs and a literal ",", deduped', () => {
    assert.equal(tt.formatTagSlugsParam(['billing', 'café', 'billing']), 'billing,caf%C3%A9')
    assert.deepEqual(tt.parseTagSlugsParam(tt.formatTagSlugsParam(['a', 'café'])), ['a', 'café'])
  })
  it('toggle adds at the end, removes an active tag, keeps a full filter, ignores a bad slug', () => {
    assert.deepEqual(tt.toggleTagSlug(['a'], 'B'), ['a', 'b'])
    assert.deepEqual(tt.toggleTagSlug(['a', 'b'], 'a'), ['b'])
    assert.deepEqual(tt.toggleTagSlug(['a', 'a'], 'c'), ['a', 'c'])
    const ten = Array.from({ length: 10 }, (_, i) => `t${i}`)
    assert.deepEqual(tt.toggleTagSlug(ten, 'x'), ten)
    assert.deepEqual(tt.toggleTagSlug(ten, 't3').length, 9)
    assert.deepEqual(tt.toggleTagSlug(['a'], 'x,y'), ['a'])
  })
  it('hasEveryTag is AND, not OR', () => {
    assert.equal(tt.hasEveryTag(['a', 'b', 'c'], ['a', 'b']), true)
    assert.equal(tt.hasEveryTag(['a'], ['a', 'b']), false)
    assert.equal(tt.hasEveryTag(undefined, []), true)
  })
})

describe('orderTopicTags: most used at the edge new lines land (spec 196 D5)', () => {
  const list = [{ slug: 'b', count: 2 }, { slug: 'a', count: 2 }, { slug: 'top', count: 9 }, { slug: 'low', count: 1 }]
  it('newest-first: most used at the top, ties by slug', () => {
    assert.deepEqual(tt.orderTopicTags(list, false).map((t) => t.slug), ['top', 'a', 'b', 'low'])
  })
  it('newest-last: most used at the bottom', () => {
    assert.deepEqual(tt.orderTopicTags(list, true).map((t) => t.slug), ['low', 'b', 'a', 'top'])
  })
  it('leaves its input alone', () => {
    tt.orderTopicTags(list, true)
    assert.equal(list[0].slug, 'b')
  })
})

describe('mayEditTopicTags: author (typed_by) or admin in any role; channel topics only', () => {
  const topic = { task_id: 'T1', channel: 'general', from: 'HUM-2' }
  const dev = { tenantOwner: false, role: 'developer', roles: ['developer'] }
  it('the author, with or without @box', () => {
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-2@browser', dev), true)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-3', dev), false)
  })
  it('a terminal-typed topic is the typing human\'s, not the agent\'s', () => {
    const typed = { task_id: 'T2', channel: 'general', from: 'c-004', typed_by: 'HUM-7' }
    assert.equal(tt.mayEditTopicTags(typed, 'HUM-7', dev), true)
    assert.equal(tt.mayEditTopicTags(typed, 'c-004', dev), false)
  })
  it('a developer whose second role is admin, the tenant owner, a biz_owner', () => {
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-3', { role: 'developer', roles: ['developer', 'admin'] }), true)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-3', { role: 'developer', roles: [], tenantOwner: true }), true)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-3', { role: 'biz_owner', roles: [] }), true)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-3', null), false)
  })
  it('never a DM, the lobby, an archived topic or a demo visitor, even for the author', () => {
    const admin = { role: 'admin', roles: ['admin'] }
    assert.equal(tt.mayEditTopicTags({ ...topic, channel: null }, 'HUM-2', admin), false)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-2', admin, 'T1'), false)
    assert.equal(tt.mayEditTopicTags({ ...topic, archived_at: '2026-11-30T00:00:00Z' }, 'HUM-2', admin), false)
    assert.equal(tt.mayEditTopicTags(topic, 'HUM-2', admin, '', true), false)
    assert.equal(tt.mayEditTopicTags(null, 'HUM-2', admin), false)
  })
})

/* three channel topics and a DM: t1 billing+q4, t2 billing, t3 q4, d1 (DM) billing */
const msg = (task_id, channel, ts) => ({ msg_id: 'm-' + task_id, task_id, channel, from: 'HUM-1', to: '', body: task_id, ts, is_parent: 1 })
const mockState = () => ({
  me: { id: 'HUM-1' },
  messages: [msg('t1', 'general', '2026-11-30T10:00:00Z'), msg('t2', 'ops', '2026-11-30T10:01:00Z'),
    msg('t3', 'general', '2026-11-30T10:02:00Z'), msg('d1', null, '2026-11-30T10:03:00Z')],
  topicTags: { t1: ['billing', 'q4'], t2: ['billing'], t3: ['q4'], d1: ['billing'] },
})

describe('the mock client: multi-tag AND across channels, channel topics only', () => {
  it('one tag lists its channel topics from every channel, never the DM', () => {
    const ids = mockListTopics(mockState(), { tags: ['billing'] }).topics.map((t) => t.task_id).sort()
    assert.deepEqual(ids, ['t1', 't2'])
  })
  it('two tags list only the topics carrying both', () => {
    const page = mockListTopics(mockState(), { tags: ['billing', 'q4'] })
    assert.deepEqual(page.topics.map((t) => t.task_id), ['t1'])
    assert.deepEqual(page.topics[0].tags, ['billing', 'q4'])
  })
  it('no tags: every topic, as before', () => {
    assert.equal(mockListTopics(mockState(), {}).topics.length, 4)
  })
  it('the tag list counts channel topics only, most used first', () => {
    assert.deepEqual(mockListTopicTags(mockState()).tags, [{ slug: 'billing', count: 2 }, { slug: 'q4', count: 2 }])
  })
  it('add is idempotent and refuses an 11th tag, a DM and a ","; remove drops it', () => {
    const s = mockState()
    assert.deepEqual(mockAddTopicTag(s, 't2', 'billing').tags, ['billing'])
    assert.deepEqual(mockAddTopicTag(s, 't2', 'alpha').tags, ['alpha', 'billing'])
    s.topicTags.t3 = Array.from({ length: 10 }, (_, i) => `t${i}`)
    assert.throws(() => mockAddTopicTag(s, 't3', 'x'), (e) => e.token === 'too_many_tags')
    assert.throws(() => mockAddTopicTag(s, 'd1', 'x'), (e) => e.token === 'not_a_topic')
    assert.throws(() => mockAddTopicTag(s, 't1', 'a,b'), (e) => e.token === 'bad_tag')
    assert.deepEqual(mockRemoveTopicTag(s, 't1', 'q4').tags, ['billing'])
  })
})

describe('the live client: tag= is comma-separated, rows keep their tags', () => {
  it('listTopics({ tags }) asks /v1/view/topics?tag=a,b; listTopicTags reads /v1/view/topic-tags', async () => {
    const urls = []
    const fetchFn = async (url) => {
      urls.push(String(url))
      const body = String(url).includes('topic-tags')
        ? { tags: [{ slug: 'billing', count: 3 }] }
        : { topics: [{ task_id: 't1', channel: 'general', first_ts: 'x', subject: 's', tags: ['billing', 'q4'] }], next: null }
      return new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const api = createSpoolClient({ fetchFn, mock: false, base: 'https://hub.example.com', token: 'tok' })
    const page = await api.listTopics({ tags: ['billing', 'q4'], perTopic: 1 })
    const q = new URL(urls[0]).searchParams
    assert.equal(q.get('tag'), 'billing,q4')
    assert.deepEqual(page.topics[0].tags, ['billing', 'q4'])
    assert.deepEqual(await api.listTopicTags(), [{ slug: 'billing', count: 3 }])
    assert.match(urls[1], /\/v1\/view\/topic-tags$/)
  })
})

/* ---- the store over a fake client and a fake live socket ---- */
const fake = { tags: [], pages: [], calls: [] }
const frames = []
const reconnects = []
const fakeApi = {
  mock: false,
  async listTopicTags() { fake.calls.push('tags'); return fake.tags.map((t) => ({ ...t })) },
  async listTopics(opts) { fake.calls.push(['topics', opts.tags.join(',')]); return fake.pages.shift() || { topics: [], next: null } },
  async addTopicTag(task_id, slug) { fake.calls.push(['add', task_id, slug]); return { task_id, tags: ['billing', slug], set_by: 'HUM-1', set_at: 'x' } },
  async removeTopicTag(task_id, slug) { fake.calls.push(['remove', task_id, slug]); return { task_id, tags: [], set_by: 'HUM-1', set_at: 'x' } },
}
const storeMod = await importTsStubbed('src/stores/topic-tags.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => 30 }, // SPL-6933: the default page
  '~/composables/useSpoolApi': { useSpoolApi: () => fakeApi },
  '~/composables/useLive': { useLive: () => ({ onTopic: (fn) => frames.push(fn), onReconnected: (fn) => reconnects.push(fn) }) },
}, { client: true })

describe('stores/topic-tags.ts: counts and the AND list stay live', () => {
  let store
  const send = (f) => frames.at(-1)(f)
  beforeEach(async () => {
    setActivePinia(createPinia())
    frames.length = 0
    reconnects.length = 0
    Object.assign(fake, { tags: [{ slug: 'billing', count: 2 }, { slug: 'q4', count: 1 }], calls: [] })
    fake.pages = [{ topics: [
      { task_id: 't1', channel: 'general', tags: ['billing', 'q4'] },
      { task_id: 't9', channel: 'ops', tags: ['billing', 'q4', 'x'] },
    ], next: null }]
    store = storeMod.useTopicTagsStore()
    await store.loadTags()
    await store.loadTagged(['billing', 'q4'])
  })

  it('loads the tags and the topics carrying every active tag', () => {
    assert.deepEqual(store.tags.map((t) => t.slug), ['billing', 'q4'])
    assert.deepEqual(store.topics.map((t) => t.task_id), ['t1', 't9'])
    assert.deepEqual(fake.calls[1], ['topics', 'billing,q4'])
  })
  it('a frame dropping ONE active tag drops the card at once and recounts', () => {
    send({ type: 'topic_tags', task_id: 't1', tags: ['billing'] })
    assert.deepEqual(store.topics.map((t) => t.task_id), ['t9'])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 2 }])
  })
  it('a frame keeping every active tag keeps the card with its new tags', () => {
    send({ type: 'topic_tags', task_id: 't9', tags: ['billing', 'q4', 'x', 'y'] })
    assert.deepEqual(store.topics.find((t) => t.task_id === 't9').tags, ['billing', 'q4', 'x', 'y'])
    assert.deepEqual(store.tags.map((t) => `${t.slug}:${t.count}`), ['billing:2', 'q4:1', 'y:1'])
  })
  it('a topic newly carrying every active tag reads the list again', async () => {
    send({ type: 'topic_tags', task_id: 't5', tags: ['billing', 'q4'] })
    await tick()
    assert.ok(fake.calls.some((c) => Array.isArray(c) && c[0] === 'topics' && fake.calls.indexOf(c) > 1))
  })
  it('an archived or deleted topic leaves the list and the counts', () => {
    send({ type: 'topic_archived', archived: true, task_id: 't1' })
    assert.deepEqual(store.topics.map((t) => t.task_id), ['t9'])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 1 }])
    send({ type: 'topic_deleted', task_id: 't9' })
    assert.deepEqual(store.topics, [])
  })
  it('addTag normalizes before the request and refuses a bad tag without one', async () => {
    await store.addTag('t1', '#Q4 Plan')
    assert.deepEqual(fake.calls.at(-1), ['add', 't1', 'q4-plan'])
    await assert.rejects(store.addTag('t1', 'a,b'), (e) => e.token === 'bad_tag')
    assert.deepEqual(fake.calls.at(-1), ['add', 't1', 'q4-plan'])
  })
  it('a reconnect reads the tags and the AND list again', async () => {
    fake.calls = []
    reconnects.at(-1)()
    await tick()
    assert.deepEqual(fake.calls, ['tags', ['topics', 'billing,q4']])
  })
})

describe('the frame and the /tag/ route', () => {
  it('topic_tags is a live frame', () => {
    assert.equal(FRAMES.topicTags, 'topic_tags')
  })
  it('/tag/<a>,<b> opens the Channels tab and is a channel conversation', () => {
    assert.equal(tabForPath('/tag/billing,q4'), 'channels')
    assert.equal(tabForPath('/tag'), 'channels')
    assert.equal(chatKind('/tag/billing'), 'channel')
    assert.equal(chatKind('/tags'), '')
  })
})
