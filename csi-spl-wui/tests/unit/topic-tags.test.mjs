// Spec 196 row T4 (SPL-6898): topic tags in the WUI, below the components.
// - utils/topic-tags.ts: the slug preview (the hub's NormalizeTopicTag), the
//   multi-tag AND route param (/tag/<a>,<b>, dedupe, cap 10), the +/✓ toggle,
//   the sidebar order by Message order, and who is OFFERED the editor (row
//   T6, poll e659ae15 A: any reader of a channel topic; never a DM, the
//   lobby, an issue discussion, an archived topic or a demo visitor);
// - the mock client's AND filter and tag writes (spool-client-mock.mjs), and
//   the live client's `tag=` query and row tags (spool-client.mjs);
// - stores/topic-tags.ts: counts and the /tag/<a>,<b> list kept live by
//   `topic_tags` frames (every active tag kept, one missing dropped);
// - the WS frame and the /tag/ route's tab and chat kind.
//
// Run: node --test tests/unit/topic-tags.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTs } from './lib/load-ts.mjs'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { mockAddTopicTag, mockGetTopic as mockGetTopicFn, mockListTopicTags, mockListTopics, mockRemoveTopicTag } from '../../src/utils/spool-client-mock.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { FRAMES } from '../../src/utils/live-ws.mjs'
import { tabForPath } from '../../src/utils/sidebar-tabs.mjs'
import { chatKind } from '../../src/utils/section-strip.mjs'
import { topicCounts } from '../../src/utils/topic-counts.mjs'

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

describe('mayEditTopicTags: any member who can read a channel topic (poll e659ae15 A, row T6)', () => {
  const topic = { task_id: 'T1', channel: 'general', from: 'HUM-2' }
  it('every reader of a channel topic, author or not: no author and no role check', () => {
    assert.equal(tt.mayEditTopicTags(topic), true)
    assert.equal(tt.mayEditTopicTags({ ...topic, from: 'c-004', typed_by: 'HUM-7' }), true)
    assert.equal(tt.mayEditTopicTags(topic, 'LOBBY'), true)
  })
  it('never a DM, the lobby, an issue discussion, an archived topic or a demo visitor', () => {
    assert.equal(tt.mayEditTopicTags({ ...topic, channel: null }), false)
    assert.equal(tt.mayEditTopicTags({ ...topic, channel: '' }), false)
    assert.equal(tt.mayEditTopicTags(topic, 'T1'), false)
    assert.equal(tt.mayEditTopicTags({ ...topic, channel: 'issues' }), false)
    assert.equal(tt.mayEditTopicTags({ ...topic, archived_at: '2026-11-30T00:00:00Z' }), false)
    assert.equal(tt.mayEditTopicTags({ ...topic, archivedAt: '2026-11-30T00:00:00Z' }), false)
    assert.equal(tt.mayEditTopicTags(topic, '', true), false)
    assert.equal(tt.mayEditTopicTags(null), false)
  })
})

/* SPL-7359: the demo flag was there, but no caller passed it, so a demo
   visitor saw + Add tag and Edit tags and got 403 demo_read_only on use */
describe('isDemoVisitor: a demo_user viewer is never offered the tag editor (SPL-7359, 3.2)', () => {
  const topic = { task_id: 'T1', channel: 'general', from: 'HUM-2' }
  it('demo_user as the role or in the role set; any other member or no answer is not', () => {
    assert.equal(tt.isDemoVisitor({ role: 'demo_user', roles: ['demo_user'] }), true)
    assert.equal(tt.isDemoVisitor({ role: null, roles: ['demo_user'] }), true)
    assert.equal(tt.isDemoVisitor({ role: 'developer', roles: ['developer', 'admin'] }), false)
    assert.equal(tt.isDemoVisitor({ role: 'channel_guest', roles: [] }), false)
    assert.equal(tt.isDemoVisitor(null), false)
    assert.equal(tt.mayEditTopicTags(topic, '', tt.isDemoVisitor({ role: 'demo_user', roles: ['demo_user'] })), false)
    assert.equal(tt.mayEditTopicTags(topic, '', tt.isDemoVisitor({ role: 'developer', roles: ['developer'] })), true)
  })
  /* the header (+ Add tag, both topic panes) and the card menu (Edit tags) */
  for (const file of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue', 'src/composables/useCardMove.ts']) {
    it(`${file} passes the viewer's demo answer to mayEditTopicTags`, () => {
      const src = readFileSync(new URL(`../../${file}`, import.meta.url), 'utf8')
      /* each call's argument list, from mayEditTopicTags( to the lobby task argument and what follows it */
      const calls = src.split('mayEditTopicTags(').slice(1).map((c) => c.slice(0, c.indexOf('lobbyTask.value') + 60))
      assert.ok(calls.length > 0, `${file}: no mayEditTopicTags call`)
      for (const c of calls) assert.match(c, /lobbyTask\.value, isDemoVisitor\(access\.me\)\)/, `${file}: ${c}`)
    })
  }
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
    assert.deepEqual(mockListTopicTags(mockState()).tags, [
      { slug: 'billing', count: 2, topics: [{ task_id: 't1', count: 1 }, { task_id: 't2', count: 1 }] },
      { slug: 'q4', count: 2, topics: [{ task_id: 't1', count: 1 }, { task_id: 't3', count: 1 }] },
    ])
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
        ? { tags: [{ slug: 'billing', count: 3, topics: [{ task_id: 't1', count: 4 }, { task_id: '', count: 1 }] }, { slug: 'old-hub', count: 1 }] }
        : { topics: [{ task_id: 't1', channel: 'general', first_ts: 'x', subject: 's', tags: ['billing', 'q4'] }], next: null }
      return new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const api = createSpoolClient({ fetchFn, mock: false, base: 'https://hub.example.com', token: 'tok' })
    const page = await api.listTopics({ tags: ['billing', 'q4'], perTopic: 1 })
    const q = new URL(urls[0]).searchParams
    assert.equal(q.get('tag'), 'billing,q4')
    assert.deepEqual(page.topics[0].tags, ['billing', 'q4'])
    assert.deepEqual(await api.listTopicTags(), [{ slug: 'billing', count: 3, topics: [{ task_id: 't1', count: 4 }] }, { slug: 'old-hub', count: 1, topics: [] }],
      'SPL-8193: each row keeps its topics (a row with no task id dropped); an older hub gives []')
    assert.match(urls[1], /\/v1\/view\/topic-tags$/)
  })
  it('row T6: every list row and topic read goes to the tag store\'s tap, the reads before it taps held and handed over first', async () => {
    const reads = {
      list: { topics: [{ task_id: 't1', channel: 'general', first_ts: 'x', subject: 's', paused: false, tags: ['billing'] }, { task_id: 't2', channel: 'general', first_ts: 'x', subject: 's', paused: false }], next: null },
      full: { task_id: 't1', messages: [], next: null, paused: false, tags: ['billing', 'q4'] },
      poll: { task_id: 't1', messages: [], next: null },
    }
    let next = 'list'
    const fetchFn = async () => new Response(JSON.stringify(reads[next]), { status: 200, headers: { 'content-type': 'application/json' } })
    const api = createSpoolClient({ fetchFn, mock: false, base: 'https://hub.example.com', token: 'tok' })
    await api.listTopics({ channel: 'general' })
    const heard = []
    api.tapTopicReads((id, raw) => heard.push([id, raw && raw.tags, raw && raw.paused]))
    assert.deepEqual(heard, [['t1', ['billing'], false], ['t2', undefined, false]], 'the list read before the tap, handed over')
    next = 'full'
    await api.getTopic('t1', { order: 'desc', limit: 1 })
    next = 'poll'
    await api.getTopic('t1', { after: 'm1' })
    assert.deepEqual(heard.slice(2), [['t1', ['billing', 'q4'], false], ['t1', undefined, undefined]], 'the store tells a poll (no paused) apart')
  })
  it('row T6: the mock topic read carries the tags too', () => {
    const st = mockState()
    mockAddTopicTag(st, 't2', 'q4')
    const page = mockGetTopicFn(st, 't2', { order: 'desc', limit: 1 })
    assert.deepEqual(page.tags, ['billing', 'q4'])
    assert.equal(mockGetTopicFn(st, 't2', { after: 'x' }).tags, undefined)
  })
})

/* ---- the store over a fake client and a fake live socket ---- */
const fake = { tags: [], pages: [], calls: [] }
const frames = []
const reconnects = []
const lines = []
const fakeApi = {
  mock: false,
  async listTopicTags(o) { fake.calls.push(o?.all ? 'all' : 'tags'); return (o?.all ? fake.all : fake.tags).map((t) => ({ ...t })) },
  async listTopics(opts) { fake.calls.push(['topics', opts.tags.join(',')]); return fake.pages.shift() || { topics: [], next: null } },
  async addTopicTag(task_id, slug) { fake.calls.push(['add', task_id, slug]); return { task_id, tags: ['billing', slug], set_by: 'HUM-1', set_at: 'x' } },
  async removeTopicTag(task_id, slug) { fake.calls.push(['remove', task_id, slug]); return { task_id, tags: [], set_by: 'HUM-1', set_at: 'x' } },
  tapTopicReads(fn) { readSubs.push(fn) },
}
const readSubs = []
const storeMod = await importTsStubbed('src/stores/topic-tags.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => 30 }, // SPL-6933: the default page
  '~/composables/useSpoolApi': { useSpoolApi: () => fakeApi },
  '~/composables/useLive': { useLive: () => ({ onTopic: (fn) => frames.push(fn), onMessage: (fn) => lines.push(fn), onReconnected: (fn) => reconnects.push(fn) }) },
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
  it('spec 209 section 5: the Views section\'s list counts every kind and follows a topic\'s frames; it is read only once asked for', async () => {
    assert.ok(!fake.calls.includes('all'))
    fake.all = [{ slug: 'billing', count: 5 }, { slug: 'q4', count: 1 }]
    await store.loadAllTags()
    send({ type: 'topic_tags', task_id: 't1', tags: ['billing'] })
    assert.deepEqual(store.allTags, [{ slug: 'billing', count: 5 }])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 2 }])
    fake.calls.length = 0
    reconnects.at(-1)()
    await tick()
    assert.ok(fake.calls.includes('all') && fake.calls.includes('tags'))
  })
  it('addTag normalizes before the request and refuses a bad tag without one', async () => {
    await store.addTag('t1', '#Q4 Plan')
    assert.deepEqual(fake.calls.at(-1), ['add', 't1', 'q4-plan'])
    await assert.rejects(store.addTag('t1', 'a,b'), (e) => e.token === 'bad_tag')
    assert.deepEqual(fake.calls.at(-1), ['add', 't1', 'q4-plan'])
  })
  it('row T6: a topic read notes a topic first seen without a count change, and recounts one whose tags moved', () => {
    const read = (id, tags) => readSubs.at(-1)(id, { paused: false, ...(tags ? { tags } : {}) })
    read('t7', ['billing'])
    assert.deepEqual(store.tagsByTask.t7, ['billing'])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 2 }, { slug: 'q4', count: 1 }], 'the list read counted it already')
    read('t7', ['billing'])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 2 }, { slug: 'q4', count: 1 }], 'the same tags again: no change')
    readSubs.at(-1)('t7', { messages: [] })
    assert.deepEqual(store.tagsByTask.t7, ['billing'], 'an after= poll (no paused) says nothing about tags')
    read('t8')
    assert.deepEqual(store.tagsByTask.t8, [], 'a read without tags is an untagged topic')
    read('t1', ['billing'])
    assert.deepEqual(store.tags, [{ slug: 'billing', count: 2 }], 't1 lost q4 while offline: counted once')
    assert.deepEqual(store.topics.map((t) => t.task_id), ['t9'], 'and it leaves the AND list')
  })
  it('SPL-8193: a live channel line counts once on its topic\'s tag rows; a DM line or a repeat does not', async () => {
    fake.tags = [{ slug: 'billing', count: 1, topics: [{ task_id: 't1', count: 2 }] }]
    await store.loadTags()
    const line = (m) => lines.at(-1)(m)
    line({ msg_id: 'm1', task_id: 't1', channel: 'general' })
    line({ msg_id: 'm1', task_id: 't1', channel: 'general' })
    line({ msg_id: 'm2', task_id: 't1', channel: null })
    assert.deepEqual(store.tags[0].topics, [{ task_id: 't1', count: 3 }])
  })
  it('a reconnect reads the tags and the AND list again', async () => {
    fake.calls = []
    reconnects.at(-1)()
    await tick()
    assert.deepEqual(fake.calls, ['tags', ['topics', 'billing,q4']])
  })
})

describe('SPL-8193: a tag row sums new / total over its topics, as their cards count', () => {
  /* t1 has 5 lines (4 replies), read at 1: 3 new; t2 has 3 lines, read at 2 (all): 0 new; t3 never opened: 0 new */
  const seen = { t1: 1, t2: 2 }
  const unreadOf = (id, replies) => (id in seen ? Math.max(0, replies - seen[id]) : 0) // the topicUnread rule
  const cardOf = (id, replies) => topicCounts(replies, unreadOf(id, replies)) // as the sidebar passes it
  const billing = [{ task_id: 't1', count: 5 }, { task_id: 't2', count: 3 }]
  const q4 = [{ task_id: 't1', count: 5 }, { task_id: 't3', count: 2 }]
  it('total = every topic card\'s total (its lines, the opener in); new = their unread replies', () => {
    assert.deepEqual(tt.tagNewTotal(billing, cardOf), { unseen: 3, total: 8 })
  })
  it('a topic with two tags counts under both rows', () => {
    assert.deepEqual(tt.tagNewTotal(q4, cardOf), { unseen: 3, total: 7 })
  })
  it('a read topic adds 0 new, and so does one never opened', () => {
    assert.deepEqual(tt.tagNewTotal([{ task_id: 't2', count: 3 }], cardOf), { unseen: 0, total: 3 })
    assert.deepEqual(tt.tagNewTotal([{ task_id: 't3', count: 2 }], cardOf), { unseen: 0, total: 2 })
  })
  it('new never exceeds the replies; no topics sum to 0 / 0', () => {
    assert.deepEqual(tt.tagNewTotal([{ task_id: 't1', count: 2 }], (id, replies) => topicCounts(replies, 9)), { unseen: 1, total: 2 })
    assert.deepEqual(tt.tagNewTotal(undefined, cardOf), { unseen: 0, total: 0 })
  })
  it('the tag page and the sidebar share topicReplies and the notification store\'s topicUnread', () => {
    const page = readFileSync(new URL('../../src/pages/tag/[slug].vue', import.meta.url), 'utf8')
    assert.match(page, /:unread-for="unreadOf"/)
    assert.match(page, /notes\.topicUnread\(taskId, repliesOf\(taskId\)\)/)
    const side = readFileSync(new URL('../../src/components/SidebarTopicTags.vue', import.meta.url), 'utf8')
    assert.match(side, /tagNewTotal\(tag\.topics, \(id, replies\) => topicCounts\(replies, notes\.topicUnread\(id, replies\)\)\)/)
  })
})

describe('SPL-8193: the store keeps each tag row\'s topics live', () => {
  const rows = () => [
    { slug: 'billing', count: 2, topics: [{ task_id: 't1', count: 5 }, { task_id: 't2', count: 3 }] },
    { slug: 'q4', count: 1, topics: [{ task_id: 't1', count: 5 }] },
  ]
  it('recountTags: a removed tag drops the topic from that row; an added one brings its line count', () => {
    const out = storeMod.recountTags(rows(), ['billing'], ['q4'], 't2')
    assert.deepEqual(out, [
      { slug: 'q4', count: 2, topics: [{ task_id: 't1', count: 5 }, { task_id: 't2', count: 3 }] },
      { slug: 'billing', count: 1, topics: [{ task_id: 't1', count: 5 }] },
    ])
  })
  it('countLine: a new line of a tagged topic counts on every row holding it; another topic changes nothing', () => {
    const out = storeMod.countLine(rows(), 't1')
    assert.deepEqual(out.map((r) => r.topics.find((tp) => tp.task_id === 't1').count), [6, 6])
    assert.equal(storeMod.countLine(rows(), 't9'), null)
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
