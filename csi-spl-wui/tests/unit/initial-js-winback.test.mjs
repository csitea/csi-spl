// SPL-7333 (spec 027): win back first-load JS so the vue-i18n security bump
// (SPL-7332) fits under ci_initial_gzip_kb and ci_home_gzip_kb. Two cuts:
//
// - the channel store's send path (mock and live send, the ack's landing,
//   the multicast, the file upload) is stores/channel-send.ts, loaded with
//   the first send: stores/channel.ts is on the initial script and nothing
//   sends at first paint;
// - spool-client.mjs keeps stubs for search, searchOperators (their bodies
//   ride search-results.mjs, which the first search loads anyway) and
//   setTopicPriority (a write, in the lazy half like setTopicPaused).
//
// Measured (CI node 22.23.5, wf 10 generate env, same box, n=2 per arm): the
// numbers are in the commit body. This test counts what the gain rests on: the
// send-path and search-body markers left in the two entry-chunk files (0) and
// the static imports channel.ts makes (pinned). Red control: on the parent
// tree the marker counts are 8 and 5 and the import count is 16.
//
// Run: node --test tests/unit/initial-js-winback.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'

const read = (rel) => readFileSync(fileURLToPath(new URL(rel, import.meta.url)), 'utf8')
const store = read('../../src/stores/channel.ts')
const send = read('../../src/stores/channel-send.ts')
const client = read('../../src/utils/spool-client.mjs')
const results = read('../../src/utils/search-results.mjs')

/* what only the send path uses: each must be in channel-send.ts, none in channel.ts */
const SEND_MARKERS = ['sendWithResend', 'uploadWithFreshToken', 'rowFromAck', 'isEmptySend', 'takeMsgId', 'mockAckHold', 'liveSendFrame', 'MC_PARALLEL']
/* what only a search or a priority write uses: none in spool-client.mjs */
const CLIENT_MARKERS = ['searchApiQuery', 'mockSearchAnswer', 'mockSearchFault', 'live(`/v1/view/search?', 'mockSetTopicPriority']
const count = (src, markers) => markers.filter((m) => src.includes(m)).length
const staticImports = (src) => [...src.matchAll(/^import (?!type )[\s\S]*? from '([^']+)'/gm)].map((m) => m[1])

describe('the channel store\'s send path is out of the initial JS (SPL-7333)', () => {
  it('channel.ts holds 0 send-path markers; channel-send.ts holds all of them', () => {
    assert.equal(count(send, SEND_MARKERS), SEND_MARKERS.length, 'control: the markers name the moved code')
    assert.equal(count(store, SEND_MARKERS), 0)
  })

  it('channel.ts makes 15 static imports, none of the send path\'s own modules', () => {
    const mods = staticImports(store)
    for (const m of ['~/stores/channel-send', '~/utils/send-failure.mjs', '~/utils/upload-retry.mjs']) assert.ok(!mods.includes(m), m)
    /* 14 -> 15 (SPL-9724): chunk-reload.ts, on the initial script already through its plugin */
    assert.equal(mods.length, 15, mods.join(' '))
  })

  it('channel.ts loads channel-send.ts only with import(), once, read as a member', () => {
    assert.equal(store.match(/import\('~\/stores\/channel-send'\)/g)?.length, 2, 'one load and one type-only read')
    assert.match(store, /import\('~\/stores\/channel-send'\)\.then\(\(m\) => m\.channelSendSteps\(s, d\)/)
    assert.doesNotMatch(store, /(?<![.\w])channelSendSteps\(/)
  })

  it('the lazy resend throws offline when the send answered `waiting` (SPL-7333 W1)', () => {
    assert.match(store, /\(await again\.send\(\.\.\.a\) as \{ waiting\?: boolean \}\)\.waiting\) throw offlineError\(\)/)
  })

  it('the store still exposes send, sendMulticast and uploadFiles', () => {
    for (const name of ['send', 'sendMulticast', 'uploadFiles']) assert.match(store, new RegExp(`\\b${name}: async \\(`), name)
  })
})

describe('search and the priority write are out of spool-client.mjs (SPL-7333)', () => {
  it('spool-client.mjs holds 0 search-body or priority-write markers', () => {
    assert.equal(count(results + read('../../src/utils/search.mjs') + read('../../src/utils/spool-client-lazy.mjs'), CLIENT_MARKERS), CLIENT_MARKERS.length, 'control: the markers name the moved code')
    assert.equal(count(client, CLIENT_MARKERS), 0)
  })

  it('search and searchOperators are one import() of search-results.mjs each', () => {
    assert.equal(client.match(/import\('\.\/search-results\.mjs'\)/g)?.length, 2)
    assert.doesNotMatch(client, /^import[^\n]*search-results/m)
  })

  it('setTopicPriority is a lazy-half method and still notes the answer (mock)', async () => {
    assert.equal(typeof lazySpoolMethods.setTopicPriority, 'function')
    const c = createSpoolClient({ mock: true })
    /* no onTopicPriority here: in mock mode it opens a BroadcastChannel that keeps node running */
    const out = await c.setTopicPriority('t-prio', 2)
    assert.equal(out.priority, 2)
    assert.equal(c.topicPriorityOf('t-prio'), 2)
  })

  it('a mock search still answers through search-results.mjs', async () => {
    const c = createSpoolClient({ mock: true })
    const res = await c.search({ q: 'hello' })
    assert.ok(res && typeof res === 'object' && res.groups, 'a normalised answer')
    assert.ok(Array.isArray(await c.searchOperators()))
  })
})
