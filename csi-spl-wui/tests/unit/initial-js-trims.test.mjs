// Perf audit round 3, lane F: two trims of the live initial JS.
//
// P3-15: the mock tenant's data stays out of it. spool-client.mjs is in the
// entry chunk, so it reaches mock-data.mjs only through import(). Nuxt
// auto-imports every utils/ export: a bare `cloneMock` / `MOCK_*` name in
// spool-client.mjs (even a destructured one) makes it inject a STATIC import,
// and the data rides every first load again (measured: ci_initial_gzip_kb
// 148.8 with one, 147.5 without).
//
// P3-30: the client's writers, admin and issue calls live in
// spool-client-lazy.mjs; spool-client.mjs keeps a stub per name that loads
// that chunk on first use. The same auto-import trap applies to it.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'
import { seedMock } from '../../src/utils/mock-data.mjs'

const read = (rel) => readFileSync(fileURLToPath(new URL(rel, import.meta.url)), 'utf8')
const exportsOf = (src) => [...src.matchAll(/^export (?:async )?(?:const|function) (\w+)/gm)].map((m) => m[1])
const client = read('../../src/utils/spool-client.mjs')
const lazySrc = read('../../src/utils/spool-client-lazy.mjs')
const bare = (name) => new RegExp(`(?<![.\\w'])${name}\\b`)

describe('mock data out of the live initial JS (P3-15)', () => {
  it('spool-client.mjs names no mock-data export bare and imports it only dynamically', () => {
    const names = exportsOf(read('../../src/utils/mock-data.mjs'))
    assert.ok(names.includes('cloneMock'), 'control: the export scan sees cloneMock')
    assert.doesNotMatch(client, /^import[^\n]*mock-data/m)
    for (const name of names) assert.doesNotMatch(client, bare(name), `${name} must be read as a member (data.${name}), never bare`)
  })

  it('SPL-9232: the mock store is seeded and its tab frames wired outside the entry chunk', () => {
    for (const frag of ['spool.mock.extra-messages', 'openInvite', 'agentMembers', 'issueBook', 'onMockLive', 'createMockDirectory', 'createMockTenant', 'issues mock is not bound']) {
      assert.ok(!client.includes(frag), `${frag} must not be in spool-client.mjs`)
    }
    const mk = {}
    seedMock(mk)
    const st = mk.state
    assert.throws(() => mk.issuesMock(), (e) => e.token === 'no_mock')
    const book = mk.issuesMock((me) => ({ me }))
    assert.deepEqual(book, { me: 'HUM-1' })
    assert.equal(st.issueBook(), book, 'the #issues topics and the issue calls read one book')
    assert.deepEqual([st.memberships, st.openInvite, st.agentMembers].map((o) => Object.keys(o).length), [0, 0, 0])
    assert.ok(st.messages.length > 0)
  })

  it('useLive takes the lobby id from mock-ids.ts, not mock-data.mjs', () => {
    const src = read('../../src/composables/useLive.ts')
    assert.doesNotMatch(src, /mock-data/)
    assert.match(src, /from '~\/utils\/mock-ids'/)
  })

  it('a mock client\'s first calls wait for the lazily loaded mock data', async () => {
    const c = createSpoolClient({ mock: true })
    const [channels, roster] = await Promise.all([c.listChannels(), c.listRoster()])
    assert.ok(channels.length > 0)
    assert.equal(roster.me.id, 'HUM-1')
    assert.equal(c.hasToken(), false, 'a sync method stays sync')
  })
})

describe('the client\'s lazy half (P3-30)', () => {
  const stubs = [...client.match(/const LAZY_METHODS = \[([\s\S]*?)\]/)[1].matchAll(/'(\w+)'/g)].map((m) => m[1])

  it('LAZY_METHODS names exactly what spool-client-lazy.mjs carries', () => {
    assert.ok(stubs.length >= 40, `control: the stub list parsed (${stubs.length})`)
    assert.deepEqual([...stubs].sort(), Object.keys(lazySpoolMethods).sort())
  })

  it('a moved method is no longer defined in spool-client.mjs', () => {
    for (const name of stubs) assert.doesNotMatch(client, new RegExp(`async ${name}\\(`), name)
  })

  it('spool-client.mjs loads it only with import(), read as a member', () => {
    assert.doesNotMatch(client, /^import[^\n]*spool-client-lazy/m)
    assert.match(client, /import\('\.\/spool-client-lazy\.mjs'\)/)
    assert.doesNotMatch(client, bare('lazySpoolMethods'))
  })

  it('exports one name only: a utils/ export is a Nuxt auto-import, and createChannel etc. would collide', () => {
    assert.deepEqual(exportsOf(lazySrc), ['lazySpoolMethods'])
  })

  it('a live write goes through the stub to the hub, a live first-screen read does not load it', async () => {
    const calls = []
    const fetchFn = async (url, init) => {
      calls.push(`${(init && init.method) || 'GET'} ${url}`)
      return new Response(JSON.stringify({ channel: 'x', members: [] }), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', fetchFn })
    await c.setMembersOpenInvite('x', true)
    await c.listChannelMembers('x')
    assert.deepEqual(calls, ['PATCH https://hub.invalid/v1/channels/x', 'GET https://hub.invalid/v1/channels/x/members'])
  })

  it('a mock client\'s moved methods see the mock state', async () => {
    const c = createSpoolClient({ mock: true })
    const row = await c.createChannel({ channel_id: 'lane-f', name: 'Lane F' })
    assert.equal(row.channel_id, 'lane-f')
    const members = await c.listChannelMembers('lane-f')
    assert.deepEqual(members.members, ['HUM-1'])
    assert.ok((await c.listChannels()).some((ch) => ch.channel_id === 'lane-f'))
  })
})

describe('the phone stack out of the live initial JS (stale-login plugin)', () => {
  // A plugin is in the entry chunk. 087 T003's static import of
  // useMobileStack carried the whole phone stack into every first load:
  // ci_initial_gzip_kb 155.4 > 155 with it, 152.7 with import() (bdb0459a).
  const plugin = read('../../src/plugins/mobile-stale-login.client.ts')
  const code = plugin.replace(/\/\*[\s\S]*?\*\//g, '').replace(/'[^'\n]*'/g, "''")

  it('mobile-stale-login.client.ts loads useMobileStack only with import()', () => {
    assert.doesNotMatch(plugin, /^import[^\n]*useMobileStack/m)
    assert.match(plugin, /import\('~\/composables\/useMobileStack'\)/)
  })

  it('names useMobileStack only as a member of the loaded module (a bare name is a Nuxt auto-import)', () => {
    assert.doesNotMatch(code, bare('useMobileStack'))
    assert.match(code, /\.useMobileStack\(\)\.guardStaleLogin\(\)/)
  })
})

describe('send, select and multicast check in the lazy half (p21-01)', () => {
  // ci_initial_gzip_kb: the three bodies (and parseMention's import, uuid)
  // left the entry chunk; the first post or select of a tab waits once for
  // the lazy chunk, as every P3-30 writer does.
  const MOVED = ['sendMessage', 'topicSelect', 'multicastCheck']
  const stubs = [...client.match(/const LAZY_METHODS = \[([\s\S]*?)\]/)[1].matchAll(/'(\w+)'/g)].map((m) => m[1])
  // The eager client's own methods. A new one fails here until it is listed
  // or made lazy (LAZY_METHODS + lazySpoolMethods).
  const EAGER = [
    'bindIssuesMock', 'canMulticastCheck', 'canTopicSelect', 'fileUrl', 'getTopic', 'guessDoor', 'hasToken',
    'healthz', 'listChannels', 'listMessages', 'listRoster', 'listTopics', 'me', 'mockChannelOrder',
    'noteTopicPause', 'noteTopicPriority', 'onTopicPause', 'onTopicPriority', 'rosterView', 'search', 'searchOperators', 'setDoor',
    'setRequester', 'setSender', 'setToken', 'tapTopicReads', 'topicPauseOf', 'topicPriorityOf',
  ]

  it('the three are stubs of the lazy half, their bodies are not in spool-client.mjs', () => {
    for (const name of MOVED) {
      assert.ok(stubs.includes(name), `${name} in LAZY_METHODS`)
      assert.equal(typeof lazySpoolMethods[name], 'function', `${name} in lazySpoolMethods`)
    }
    for (const frag of ['mockSendMessage', 'mockTopicSelect', 'mockMulticastCheck', "type: 'topic_select'", "type: 'multicast_check'", 'parseMention', 'function uuid']) {
      assert.ok(!client.includes(frag), `${frag} must not be in spool-client.mjs`)
    }
  })

  it('the eager client\'s own methods equal the pinned list', () => {
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid' })
    const own = Object.entries(Object.getOwnPropertyDescriptors(c))
      .filter(([k, d]) => typeof d.value === 'function' && !stubs.includes(k)).map(([k]) => k).sort()
    assert.deepEqual(own, EAGER)
  })

  it('canTopicSelect / canMulticastCheck stay synchronous and follow setRequester', () => {
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid' })
    assert.equal(c.canTopicSelect(), false)
    assert.equal(c.canMulticastCheck(), false)
    c.setRequester(async () => ({}))
    assert.equal(c.canTopicSelect(), true)
    assert.equal(c.canMulticastCheck(), true)
    assert.equal(createSpoolClient({ mock: true }).canTopicSelect(), true)
  })

  it('live: send and the two requests go through the stubs to the socket, frames unchanged', async () => {
    const sent = []
    const asked = []
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', sender: async (f) => { sent.push(f); return { msg_id: 'm1', cursor: 7, received_at: '2026-11-29T00:00:00Z' } } })
    await assert.rejects(c.topicSelect({ req_id: 'r0' }), (e) => e.token === 'no_socket')
    c.setRequester(async (f) => { asked.push(f); return { type: 'answer', req_id: f.req_id } })
    const row = await c.sendMessage({ channel: 'general', text: '@c-001 hi', task_id: 't1', mc_id: 'mc' })
    assert.deepEqual(sent, [{ task_id: 't1', kind: 'note', body: 'hi', files: [], mc_id: 'mc', to: 'c-001', channel: 'general' }])
    assert.equal(row.msg_id, 'm1')
    assert.equal(row.cursor, 7)
    await c.topicSelect({ req_id: 'r1', action: 'move', task_ids: ['t1'], patterns: ['x*'] })
    await c.multicastCheck({ req_id: 'r2', task_ids: ['t1'], body: 'b' })
    assert.deepEqual(asked, [
      { type: 'topic_select', req_id: 'r1', action: 'move', task_ids: ['t1'], patterns: ['x*'] },
      { type: 'multicast_check', req_id: 'r2', task_ids: ['t1'], files: [], body: 'b' },
    ])
  })

  it('two lazy calls in a row keep their order (both await the one loadLazy promise)', async () => {
    const order = []
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', sender: async (f) => { order.push(`send:${f.task_id}`); return {} } })
    c.setRequester(async (f) => { order.push(`${f.type}:${f.req_id}`); return {} })
    await Promise.all([c.topicSelect({ req_id: 'a' }), c.sendMessage({ channel: 'g', text: 'x', task_id: 'b' }), c.multicastCheck({ req_id: 'c' })])
    assert.deepEqual(order, ['topic_select:a', 'send:b', 'multicast_check:c'])
  })
})
