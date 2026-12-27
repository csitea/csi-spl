// SPL-9668 part 2 (spec 150 3.2; owner HUM-10, t1 8359ccff msg 5efe624f: "on
// the top should be: 1. the priority 1, 1, 1, 1 2. 2, 2, 2 ..."): a channel's
// list sorted by Priority is paged by the hub in that order.
// - spool-client: `dir` goes out as sort=priority&dir=, never without it;
// - stores/channel.ts: the first read, Load more and a change of the order; the
//   window keeps the first by priority, not the newest; a live message or a
//   `topic_priority` frame of a topic no page brought reads that topic once;
//   a DM and #issues ask for no order;
// - an older hub (last-update pages) still pages, the rows sorted here.
// Run: node --test tests/unit/channel-priority-paging.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { computed, ref, shallowRef } from 'vue'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { priorityOrder } from '../../src/utils/priority-place.mjs'
import { mockTopicPage } from '../../src/utils/spool-client-mock.mjs'

describe('spool-client: sort=priority&dir=', () => {
  const urls = []
  const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', fetchFn: async (u) => {
    urls.push(new URL(u).searchParams)
    return new Response(JSON.stringify({ topics: [], next: null }), { status: 200, headers: { 'content-type': 'application/json' } })
  } })
  it('listMessages passes dir and before to the topic list; no dir, no sort', async () => {
    await c.listMessages({ channel: 'alpha', dir: 'desc', before: 'P' })
    await c.listMessages({ channel: 'alpha' })
    assert.deepEqual(urls.map((q) => [q.get('sort'), q.get('dir'), q.get('before')]), [['priority', 'desc', 'P'], [null, null, null]])
  })
})

/* 8 topics of #alpha, t1 the oldest; t1 is priority 1, t2 is 5, the rest unset (3) */
const at = (n) => `2026-12-01T10:${String(n).padStart(2, '0')}:00Z`
const line = (id, n, extra = {}) => ({ msg_id: `m-${id}`, task_id: id, ts: at(n), from: 'HUM-2', kind: 'note', body: id, channel: 'alpha', parent_task_id: null, is_parent: 1, ...extra })
const hub = { rows: [], prio: {}, old: false, reads: [], topicReads: [] }
const known = new Map()
const subs = new Set()
const note = (id, p) => { known.set(id, p); for (const fn of subs) fn(id, p) }
const api = {
  mock: false, configError: '', tenant: 't',
  async listMessages(q) {
    hub.reads.push([q.channel || q.peer, q.dir || '', q.before || '', Boolean(q.changedSince)])
    const page = mockTopicPage(hub.rows, hub.prio, { size: 3, old: hub.old, before: q.before, dir: q.dir })
    for (const [id, t] of Object.entries(page.totals)) note(id, t.priority)
    return page
  },
  async getTopic(id) {
    hub.topicReads.push(id)
    note(id, hub.prio[id] || 3)
    return { task_id: id, messages: hub.rows.filter((m) => m.task_id === id).reverse(), next: null }
  },
  topicPriorityOf: (id) => known.get(id),
  noteTopicPriority: note,
  onTopicPriority(fn) { subs.add(fn); return () => subs.delete(fn) },
}
let size = 3
Object.assign(globalThis, { ref, computed, shallowRef, useNuxtApp: () => ({ $i18n: { t: (k) => k } }) })
globalThis.window ??= { addEventListener() {} }
const mod = await importTsStubbed('src/stores/channel.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => size },
  '~/composables/useSpoolApi': { useSpoolApi: () => api },
  '~/composables/useLive': { useLive: () => ({ ensure: () => null, identity: { value: 'HUM-1' }, state: { value: 'open' }, onReconnected() {}, onTopic() {} }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: async () => {} }) },
  '~/stores/notification': { useNotificationStore: () => ({ topicUnread: () => 0 }) },
  '~/composables/useFreshTopics': { useFreshTopics: () => ({ note() {} }) },
}, { client: true })
const settle = async () => { for (let i = 0; i < 30; i++) await new Promise((r) => setTimeout(r, 0)) }
const ids = (s) => s.newestFirst.map((m) => m.task_id).join(' ')

describe('stores/channel.ts: the list sorted by Priority', () => {
  let store
  beforeEach(() => {
    setActivePinia(createPinia())
    known.clear()
    subs.clear()
    size = 3
    Object.assign(hub, { rows: [1, 2, 3, 4, 5, 6, 7, 8].map((n) => line(`t${n}`, n)), prio: { t1: 1, t2: 5 }, old: false, reads: [], topicReads: [] })
    store = mod.useChannelStore()
  })

  it('the first read is in order, and Load more goes on with next to the last topic', async () => {
    await store.setListDir('asc', priorityOrder)
    assert.deepEqual(hub.reads, [], 'no channel open: nothing to read')
    await store.selectChannel('alpha')
    assert.equal(ids(store), 't1 t8 t7')
    await store.loadOlder()
    await store.loadOlder()
    assert.equal(ids(store), 't1 t8 t7 t6 t5 t4 t3 t2')
    assert.equal(store.hasOlder, false)
    assert.deepEqual(hub.reads, [['alpha', 'asc', '', false], ['alpha', 'asc', 'asc|t7', false], ['alpha', 'asc', 'asc|t4', false]])
  })

  it('another order reads the open channel again from its first page; the same order does not', async () => {
    await store.selectChannel('alpha')
    assert.equal(ids(store), 't8 t7 t6')
    await store.loadOlder()
    await store.setListDir('asc', priorityOrder)
    assert.equal(ids(store), 't1 t8 t7')
    await store.setListDir('asc', priorityOrder)
    await store.setListDir('desc', priorityOrder)
    assert.equal(ids(store), 't2 t8 t7')
    await store.setListDir('', priorityOrder)
    assert.equal(ids(store), 't8 t7 t6')
    assert.deepEqual(hub.reads.map((r) => r.slice(1, 3)), [['', ''], ['', '|t6'], ['asc', ''], ['desc', ''], ['', '']])
  })

  it('new discussions do not push priority 1 out of the window', async () => {
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
    for (const n of [20, 21, 22]) {
      const m = line(`n${n}`, n)
      hub.rows.push(m)
      store.ingestLive(m)
    }
    await settle()
    assert.equal(ids(store), 't1 n22 n21')
    assert.equal(store.hasOlder, true)
  })

  it('a message in a topic no page brought reads it once: its card stands by its own priority', async () => {
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
    size = 30
    store.setSearch('')
    for (const [id, n] of [['t3', 30], ['t2', 31]]) {
      const reply = line(id, n, { msg_id: `r-${id}`, is_parent: 0 })
      hub.rows.push(reply)
      store.ingestLive(reply)
      store.ingestLive({ ...reply, msg_id: `r2-${id}` })
    }
    await settle()
    assert.equal(ids(store), 't1 t3 t8 t7', 't2 (5) waits for its page')
    assert.deepEqual(hub.topicReads, ['t3', 't2'])
  })

  it('a topic_priority frame moves a held card, and brings one no page had', async () => {
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
    size = 30
    store.setSearch('')
    const frame = (id, priority) => { hub.prio[id] = priority; store.applyPriority({ type: 'topic_priority', task_id: id, priority, channel: 'alpha' }) }
    frame('t1', 4)
    await settle()
    assert.equal(ids(store), 't8 t7', 't1 (4) waits for its page')
    assert.deepEqual(hub.topicReads, [])
    frame('t2', 1)
    await settle()
    assert.equal(ids(store), 't2 t8 t7')
    store.applyPriority({ type: 'topic_priority', task_id: 'x', priority: 1, channel: 'beta' })
    await settle()
    assert.deepEqual(hub.topicReads, ['t2'], 'another channel\'s topic is not read')
  })

  /* W1 (R7 round 1): a card past the loaded end waits for its page. n: the live reply's minute */
  const reply = (id, n) => { const m = line(id, n, { msg_id: `r-${id}`, is_parent: 0 }); hub.rows.push(m); store.ingestLive(m) }
  const setPrio = (id, priority) => { hub.prio[id] = priority; store.applyPriority({ type: 'topic_priority', task_id: id, priority, channel: 'alpha' }) }
  const walk = async () => {
    const seen = [ids(store)]
    while (store.hasOlder && seen.length < 9) { await store.loadOlder(); seen.push(ids(store)) }
    return seen
  }
  const ENDS = [
    { dir: 'asc', far: 't2', p: 5, page1: 't1 t8 t7', all: 't1 t8 t7 t6 t5 t4 t3 t2' },
    { dir: 'desc', far: 't1', p: 1, page1: 't2 t8 t7', all: 't2 t8 t7 t6 t5 t4 t3 t1' },
  ]
  for (const { dir, far, p, page1, all } of ENDS) {
    const pages = [page1, all.slice(0, 17), all]
    it(`${dir}: a live reply past the loaded end waits; Load more brings every page in order`, async () => {
      await store.setListDir(dir, priorityOrder)
      await store.selectChannel('alpha')
      reply(far, 30)
      await settle()
      assert.deepEqual(await walk(), pages)
    })

    it(`${dir}: a priority that puts a discussion past the loaded end, loaded or not, waits for its page`, async () => {
      await store.setListDir(dir, priorityOrder)
      await store.selectChannel('alpha')
      setPrio('t4', p) /* not loaded */
      setPrio('t8', p) /* loaded */
      await settle()
      const three = `${page1.slice(0, 2)} t7`
      assert.equal(ids(store), three)
      const seen = await walk()
      assert.equal(seen.at(-1), `${three} t6 t5 t3 t8 t4 ${far}`)
      for (const l of seen) assert.ok(seen.at(-1).startsWith(l), `no card ahead of a page not loaded: ${l}`)
      setPrio('t8', 3)
      await settle()
      assert.equal(ids(store), `${page1} t6 t5 t3 t4 ${far}`, 'all loaded: a change moves the card at once')
    })

    it(`${dir}: a page an archive made short draws no card past its end`, async () => {
      await store.setListDir(dir, priorityOrder)
      await store.selectChannel('alpha')
      store.drop('m-t8')
      hub.rows = hub.rows.filter((m) => m.task_id !== 't8')
      reply(far, 30)
      await settle()
      assert.equal(ids(store), page1.replace(' t8', ''))
      assert.equal((await walk()).at(-1), all.replace(' t8', ''))
    })
  }

  it('the last loaded card moves up: the end stays where the page ended', async () => {
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
    size = 30
    store.setSearch('')
    setPrio('t7', 1)
    setPrio('t6', 1)
    setPrio('t4', 4)
    await settle()
    assert.equal(ids(store), 't7 t6 t1 t8')
  })

  it('under another sort a live message reads no topic', async () => {
    await store.selectChannel('alpha')
    store.ingestLive(line('t3', 30, { msg_id: 'r-t3', is_parent: 0 }))
    await settle()
    assert.deepEqual(hub.topicReads, [])
  })

  it('a DM and #issues ask for no order; a catch-up keeps the cards in it', async () => {
    await store.setListDir('asc', priorityOrder)
    await store.selectDm('c-004@box-a')
    assert.equal(store.hubDir, undefined)
    await store.selectChannel('issues')
    assert.equal(store.hubDir, undefined)
    hub.rows = hub.rows.map((m) => ({ ...m, cursor: 'c', received_at: m.ts }))
    await store.selectChannel('alpha')
    assert.equal(store.hubDir, 'asc')
    await store.catchUp()
    assert.equal(hub.reads.filter((r) => r[3]).length, 1)
    assert.equal(ids(store), 't1 t8 t7')
    assert.ok(hub.reads.filter((r) => r[0] !== 'alpha').every((r) => r[1] === ''))
  })

  it('an older hub pages by last update: the loaded rows are sorted here, and paging reaches every topic', async () => {
    hub.old = true
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
    assert.equal(ids(store), 't8 t7 t6')
    await store.loadOlder()
    await store.loadOlder()
    assert.equal(ids(store), 't1 t8 t7 t6 t5 t4 t3 t2')
    assert.equal(store.error, null)
  })
})
