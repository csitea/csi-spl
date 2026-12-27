// SPL-6933 (owner, t1 07de163f msg 31c9bdc6): "we should have a default
// setting for page size in the personal settings of the users ... the default
// should be 30 ... , but options should be any number between 1 and 999".
// - utils/page-size.mjs: the claim as a page (default 30 when unset or out of
//   range) and the Settings field's text (1..999, else refused);
// - composables/usePageSize.ts: the session claim read at call time, and the
//   capped read for an endpoint that refuses a larger limit;
// - stores/topic-tags.ts over a fake client: a page size of 5 asks the hub
//   for 5, and the default asks for 30 (one list, end to end in the store);
// - every paging list reads the page size, none keeps a fixed 30.
//
// Run: node --test tests/unit/page-size.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { computed, ref, shallowRef } from 'vue'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { PAGE_SIZE_DEFAULT, PAGE_SIZE_MAX, PAGE_SIZE_MIN, pageSizeInput, pageSizeOf } from '../../src/utils/page-size.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

describe('page-size.mjs: the claim and the field', () => {
  it('the default is 30, the range 1..999', () => {
    assert.equal(PAGE_SIZE_DEFAULT, 30)
    assert.equal(PAGE_SIZE_MIN, 1)
    assert.equal(PAGE_SIZE_MAX, 999)
  })
  it('a picked whole number 1..999 is the page', () => {
    for (const n of [1, 5, 30, 999]) assert.equal(pageSizeOf(n), n)
  })
  it('never picked or out of range is the default 30', () => {
    for (const c of [undefined, null, 0, 1000, -1, 2.5, '5', NaN, true, {}]) assert.equal(pageSizeOf(c), 30, String(c))
  })
  it('the field takes plain digits 1..999 and refuses the rest', () => {
    assert.equal(pageSizeInput('5'), 5)
    assert.equal(pageSizeInput(' 999 '), 999)
    assert.equal(pageSizeInput('1'), 1)
    for (const bad of ['', '0', '1000', '-1', '2.5', '1e2', '007', 'abc', null, undefined]) assert.equal(pageSizeInput(bad), null, String(bad))
  })
})

/** usePageSize.ts over a session store stub holding `claims`. */
async function pageSizeWith(claims) {
  return importTsStubbed('src/composables/usePageSize.ts', {
    '~/stores/session': { useSessionStore: () => ({ claims }) },
  })
}

describe('usePageSize.ts: the session claim, read at call time', () => {
  it('unset is 30; a pick is the pick; a bad claim is 30', async () => {
    assert.equal((await pageSizeWith(null)).currentPageSize(), 30)
    assert.equal((await pageSizeWith({})).currentPageSize(), 30)
    assert.equal((await pageSizeWith({ page_size: null })).currentPageSize(), 30)
    assert.equal((await pageSizeWith({ page_size: 5 })).currentPageSize(), 5)
    assert.equal((await pageSizeWith({ page_size: 0 })).currentPageSize(), 30)
  })
  it('a capped read never asks past the endpoint cap', async () => {
    assert.equal((await pageSizeWith({ page_size: 999 })).currentPageRead(50), 50)
    assert.equal((await pageSizeWith({ page_size: 5 })).currentPageRead(50), 5)
    assert.equal((await pageSizeWith(null)).currentPageRead(500), 30)
  })
})

/* ---- one list end to end in its store: the tagged topics ---- */
const asked = []
const fakeApi = {
  mock: false,
  async listTopicTags() { return [] },
  async listTopics(opts) { asked.push(opts.limit); return { topics: [], next: null } },
}
let size = 30
const storeMod = await importTsStubbed('src/stores/topic-tags.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => size },
  '~/composables/useSpoolApi': { useSpoolApi: () => fakeApi },
  '~/composables/useLive': { useLive: () => ({ onTopic() {}, onReconnected() {} }) },
}, { client: true })

describe('stores/topic-tags.ts: the hub is asked for the reader\'s page', () => {
  it('a page size of 5 asks for 5; the default asks for 30', async () => {
    setActivePinia(createPinia())
    const store = storeMod.useTopicTagsStore()
    size = 5
    await store.loadTagged(['billing'])
    size = 30
    await store.loadTagged(['q4'])
    assert.deepEqual(asked, [5, 30])
  })
})

describe('every paging list reads the page size, none a fixed 30', () => {
  const lists = {
    'src/stores/channel.ts': [/listMessages\(\{ \.\.\.where, limit: currentPageSize\(\) \}\)/, /listMessages\(\{ \.\.\.where, limit: currentPageSize\(\), before \}\)/, /visible\.value \+= currentPageSize\(\)/],
    'src/stores/live.ts': [/getTopic\(id, \{ order: 'desc', limit: currentPageSize\(\) \}\)/, /step = currentPageSize\(\)/, /limit: step, before: olderCursor\.value/],
    'src/composables/useTopicPaneRead.ts': [/limit: currentPageSize\(\), before: olderCursor\.value/],
    'src/stores/flow.ts': [/shown: ref\(currentPageSize\(\)\)/, /shown\.value \+= currentPageSize\(\)/, /listFlow\(\{ limit: currentPageRead\(FLOW_READ_MAX\)/, /const FLOW_READ_MAX = 50\n/],
    'src/stores/topic-tags.ts': [/limit: currentPageSize\(\), before \}/],
    'src/pages/issues.vue': [/const ISSUE_READ_MAX = 500\n/, /limit: currentPageRead\(ISSUE_READ_MAX\), cursor/, /unreadF\.value \? undefined : currentPageRead\(ISSUE_READ_MAX\)/],
    'src/pages/monitoring/events/index.vue': [/const q = \{ limit: currentPageSize\(\), before \}/],
    'src/plugins/lobby-warm.client.ts': [/getTopic\(id, \{ order: 'desc', limit: currentPageSize\(\) \}\)/],
  }
  for (const [rel, rx] of Object.entries(lists)) {
    it(rel, () => {
      const s = read(rel)
      for (const r of rx) assert.match(s, r, rel)
      assert.doesNotMatch(s, /limit: (30|WINDOW|FLOW_PAGE|ISSUE_PAGE|TAGGED_PAGE|EVENTS_PAGE)\b/, rel)
    })
  }
  it('the hub caps match: flow 50 (store.FlowMaxPage), issues 500 (issuePageMax)', () => {
    const api = join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal')
    assert.match(readFileSync(join(api, 'store/flow.go'), 'utf8'), /const FlowMaxPage = 50\n/)
    assert.match(readFileSync(join(api, 'hub/issues_page.go'), 'utf8'), /issuePageMax\s+= 500 /)
  })
  it('Settings -> Behaviour shows the control and saves through the auth client', () => {
    assert.match(read('src/components/settings/behaviour.vue'), /<PageSizeSetting \/>/)
    assert.match(read('src/utils/auth-client-core.mjs'), /post\('\/preferences', \{ page_size: Number\.isInteger\(size\) \? size : null \}, 'PUT'\)/)
  })
})

/* ---- the channel store's SPL-6926 short-list fill measures against the reader's page ---- */
/* A hub page of `n` topic rows that are all cards, and a cursor behind it. */
const cardRows = (from, n) => Array.from({ length: n }, (_, i) => {
  const k = String(from + i).padStart(3, '0')
  return { msg_id: `m${k}`, task_id: `t${k}`, ts: `2026-11-30T10:${String((from + i) % 60).padStart(2, '0')}:00Z`, from: 'HUM-2', kind: 'note', body: `topic ${k}`, channel: 'alpha', parent_task_id: null }
})
const chanReads = []
const chanApi = {
  mock: false, configError: '', tenant: 't',
  async listMessages(q) { chanReads.push({ limit: q.limit, before: q.before || null }); return { messages: cardRows(chanReads.length * 100, q.limit), next: `C${chanReads.length}` } },
  async listChannels() { return [] },
  onTopicPriority() {},
  topicPriorityOf() {},
}
let chanSize = 30
Object.assign(globalThis, { ref, computed, shallowRef, useNuxtApp: () => ({ $i18n: { t: (k) => k } }) })
globalThis.window ??= { addEventListener() {} }
const chanMod = await importTsStubbed('src/stores/channel.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => chanSize },
  '~/composables/useSpoolApi': { useSpoolApi: () => chanApi },
  '~/composables/useLive': { useLive: () => ({ ensure: () => null, identity: { value: 'HUM-1' }, state: { value: 'open' }, onReconnected() {} }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: async () => {} }) },
  '~/stores/notification': { useNotificationStore: () => ({ markTopicRead() {} }) },
  '~/composables/useFreshTopics': { useFreshTopics: () => ({ note() {} }) },
}, { client: true })
const settle = async () => { for (let i = 0; i < 20; i++) await new Promise((r) => setTimeout(r, 0)) }

describe('stores/channel.ts: a full first page of the reader\'s size reads nothing behind it', () => {
  it('page size 5, 5 cards and a cursor: one read, no fill, Load more shows', async () => {
    setActivePinia(createPinia())
    chanReads.length = 0
    chanSize = 5
    const store = chanMod.useChannelStore()
    await store.selectChannel('alpha')
    await settle()
    assert.deepEqual(chanReads, [{ limit: 5, before: null }], 'a 5-card page against a fixed 30 made 5 extra older-page reads')
    assert.equal(store.hasOlder, true)
  })
  it('page size 30 (the default) behaves as before', async () => {
    setActivePinia(createPinia())
    chanReads.length = 0
    chanSize = 30
    const store = chanMod.useChannelStore()
    await store.selectChannel('alpha')
    await settle()
    assert.deepEqual(chanReads, [{ limit: 30, before: null }])
    assert.equal(store.hasOlder, true)
  })
})
