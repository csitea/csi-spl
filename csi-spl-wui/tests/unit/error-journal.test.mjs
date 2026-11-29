// The error channel ported from the donor WUI: errorJournal.mjs (capture +
// redaction + reference ids), debugAudience.mjs (the fail-shut gate) and the
// wiring that feeds and shows them. The pure modules are EXECUTED, not grepped.
import { describe, it, beforeEach } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  ERROR_ID_RE,
  buildErrorRecord,
  clearErrors,
  extractErrorId,
  getErrors,
  newClientErrorId,
  noteError,
  redactPath,
  redactText,
  redactUrl,
  resetErrorJournal,
  ERROR_JOURNAL_LIMIT,
  TRANSPORT_COALESCE_MS,
} from '../../src/composables/errorJournal.mjs'
import {
  formatRecords,
  groupByOrigin,
  shouldCollapseOnRouteChange,
  summariseRecord,
} from '../../src/utils/error-journal-view.mjs'
import {
  canSeeDebugPanel,
  debugPanelVisibleFor,
  diagnosticsGranted,
} from '../../src/composables/debugAudience.mjs'
import { MAX_TRAIL_CHARS, vueComponentTrail, vueErrorInfo } from '../../src/utils/vue-error-trail.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const CLIENT = { isClient: true }

describe('errorJournal: redaction happens at capture', () => {
  it('drops the whole query string of a URL (view token, OAuth code/state)', () => {
    const u = redactUrl('https://t1.example.test/v1/view/topics?view_token=abc&code=xyz')
    assert.equal(u.origin, 'https://t1.example.test')
    assert.equal(u.path, '/v1/view/topics')
  })

  it('scrubs secrets, JWTs, bearer tokens and e-mail from free text', () => {
    const s = redactText('token=supersecretvalue Bearer abcdefghijkl eyJhbGciOi.eyJzdWIiOiIx.sig mail a.b@example.test')
    assert.equal(/supersecretvalue|abcdefghijkl|eyJhbGciOi|a\.b@example\.test/.test(s), false, s)
  })

  it('keeps route structure but still redacts a UUID-shaped segment', () => {
    assert.equal(redactPath('/v1/view/topics'), '/v1/view/topics')
    const p = redactPath('/t/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    assert.ok(p.startsWith('/t/'), p)
    assert.equal(p.includes('bbbbbbbb-bbbb'), false, p)
  })

  it('never throws on hostile input', () => {
    const bad = { toString() { throw new Error('boom') } }
    assert.equal(redactText(bad), '')
    assert.deepEqual(redactUrl(bad), { origin: '', path: '' })
    assert.equal(buildErrorRecord(null), null)
  })
})

describe('errorJournal: a hub socket refusal keeps its reason', () => {
  // live-ws rejects an error frame as Error(detail) + { token, status }
  const refusal = Object.assign(new Error('no channel development in this tenant'), { token: 'unknown_channel', status: 404 })

  it('records the refusal token as the code, and its status', () => {
    const rec = buildErrorRecord({ source: 'omnibox-send', message: 'Not sent', error: refusal })
    assert.equal(rec.code, 'unknown_channel')
    assert.equal(rec.status, 404)
    assert.equal(rec.message, 'Not sent')
  })

  it('CONTROL: without the rejection the reason is lost (what prd recorded on 2026-09-27)', () => {
    const rec = buildErrorRecord({ source: 'omnibox-send', message: 'Not sent' })
    assert.equal(rec.code, '')
    assert.equal(rec.status, 0)
  })

  it('the top-bar send notice hands its rejection to ErrorNotice', () => {
    const src = read('src/components/TopBar.vue')
    assert.match(src, /source="omnibox-send"/)
    assert.match(src, /:error="sendError\.err"/)
  })
})

describe('errorJournal: reference ids', () => {
  it('mints ERR-CLIENT-YYYYMMDD-HHMMSS-XXXX in UTC', () => {
    const id = newClientErrorId(new Date('2026-09-19T08:05:07Z'))
    assert.match(id, /^ERR-CLIENT-20260919-080507-[0-9A-F]{4}$/)
    assert.equal(ERROR_ID_RE.test(id), true)
  })

  it('admits a server id only when it is exactly an id', () => {
    assert.equal(extractErrorId({ data: { error: { error_id: 'ERR-20260919-080507-9B2F' } } }), 'ERR-20260919-080507-9B2F')
    assert.equal(extractErrorId({ data: { error: { error_id: 'ERR-20260919-080507-9B2F user@example.test' } } }), '')
    assert.equal(extractErrorId('not an id'), '')
  })
})

describe('errorJournal: the buffer', () => {
  beforeEach(() => resetErrorJournal())

  it('is a no-op on the server (nothing baked into a static page)', () => {
    assert.equal(noteError({ source: 'x', message: 'm' }, { isClient: false }), null)
    assert.equal(getErrors().length, 0)
  })

  it('ignores a cancelled request', () => {
    const abort = Object.assign(new Error('aborted'), { name: 'AbortError' })
    assert.equal(noteError({ source: 'viewer', error: abort }, CLIENT), null)
  })

  it('records, caps at the ring size, and clears', () => {
    for (let i = 0; i < ERROR_JOURNAL_LIMIT + 5; i++) noteError({ source: 'viewer', message: `m${i}` }, CLIENT)
    const all = getErrors()
    assert.equal(all.length, ERROR_JOURNAL_LIMIT)
    assert.equal(all.at(-1).message, `m${ERROR_JOURNAL_LIMIT + 4}`)
    assert.equal(ERROR_ID_RE.test(all[0].errorId), true)
    clearErrors()
    assert.equal(getErrors().length, 0)
  })

  it('stamps the resolved id on the error so the notice shows the same one', () => {
    const err = new Error('hub down')
    const rec = noteError({ source: 'viewer', error: err }, CLIENT)
    assert.equal(extractErrorId(err), rec.errorId)
  })

  it('the one-line summary leads with the reference id', () => {
    const rec = noteError({ source: 'viewer', method: 'get', url: '/v1/view/topics', status: 502 }, CLIENT)
    assert.ok(summariseRecord(rec).startsWith(rec.errorId))
    assert.ok(formatRecords([rec], { version: 'v0.1.0', page: '/' }).startsWith('spool WUI diagnostics'))
  })

  it('serializes each record as its stamped summary line plus labelled detail lines', () => {
    const rec = {
      at: '2026-09-19T09:00:00.000Z', errorId: 'ERR-CLIENT-20260919-090000-0A1B', ref: 'E1-ab12',
      method: 'GET', path: '/v1/view/topics', status: 502, origin: 'https://hub.example.com',
      source: 'viewer', route: '/lobby', message: 'Bad Gateway',
    }
    assert.deepEqual(formatRecords([rec], { env: 'dev', page: '/lobby/' }).split('\n'), [
      'spool WUI diagnostics · env dev · read on /lobby',
      '2026-09-19T09:00:00.000Z ERR-CLIENT-20260919-090000-0A1B GET /v1/view/topics 502 (E1-ab12)',
      '  origin: https://hub.example.com',
      '  source: viewer',
      '  route:  /lobby',
      '  detail: Bad Gateway',
    ])
  })

  it('groups by origin page and collapses only for stale foreign records', () => {
    const now = Date.parse('2026-09-19T10:00:00Z')
    const recs = [
      { route: '/', at: '2026-09-19T09:00:00Z' },
      { route: '/lobby', at: '2026-09-19T09:00:00Z' },
    ]
    const g = groupByOrigin(recs, '/lobby')
    assert.equal(g.here.length, 1)
    assert.equal(g.elsewhere.length, 1)
    assert.equal(shouldCollapseOnRouteChange(recs, '/channel/general', now), true)
    assert.equal(shouldCollapseOnRouteChange(recs, '/lobby', now), false)
  })
})

/* ERR-CLIENT-20261011-071556-99F1: an insertBefore render error that named no
   component. A Vue error's record carries the component trail and Vue's phase. */
describe('errorJournal: a Vue error names its component', () => {
  /* the internal instance chain Vue builds: type (__name from <script setup>, or name), parent */
  const chain = (...names) => names.reduce((parent, n) => ({ type: n ? { __name: n } : {}, parent }), null)

  it('the trail runs outermost first, innermost last, from the public instance too', () => {
    const inner = chain('App', 'TopicPane', 'LiveFeed', 'MessageCard')
    assert.equal(vueComponentTrail(inner), 'App/TopicPane/LiveFeed/MessageCard')
    assert.equal(vueComponentTrail({ $: inner }), 'App/TopicPane/LiveFeed/MessageCard')
  })

  it('an options name wins over nothing, an unnamed one is Anonymous, no instance is empty', () => {
    const inner = { type: { name: 'AsyncComponentWrapper' }, parent: { type: {}, parent: null } }
    assert.equal(vueComponentTrail(inner), 'Anonymous/AsyncComponentWrapper')
    assert.equal(vueComponentTrail(null), '')
    assert.equal(vueComponentTrail(undefined), '')
  })

  it('a deep trail keeps the innermost names under the cap', () => {
    const names = Array.from({ length: 12 }, (_, i) => `Component${String(i).padStart(2, '0')}WithALongName`)
    const t = vueComponentTrail(chain(...names))
    assert.ok(t.length <= MAX_TRAIL_CHARS, String(t.length))
    assert.ok(t.startsWith('…/'), t)
    assert.ok(t.endsWith('/Component11WithALongName'), t)
  })

  it('never throws on a hostile instance', () => {
    const bad = { get type() { throw new Error('boom') } }
    assert.equal(vueComponentTrail(bad), '')
  })

  it("Vue's info: a production error-reference link reads vue:runtime-N, a dev phase stays", () => {
    assert.equal(vueErrorInfo('https://vuejs.org/error-reference/#runtime-1'), 'vue:runtime-1')
    assert.equal(vueErrorInfo('render function'), 'render function')
    assert.equal(vueErrorInfo(undefined), '')
  })

  it('the record keeps the trail in path and the phase in code, an API record keeps its URL path', () => {
    const rec = buildErrorRecord({
      source: 'vue',
      error: { name: 'NotFoundError', message: "Failed to execute 'insertBefore' on 'Node'" },
      trail: vueComponentTrail(chain('TopicPane', 'LiveFeed', 'MessageCard')),
      code: vueErrorInfo('https://vuejs.org/error-reference/#runtime-1'),
    })
    assert.equal(rec.path, 'TopicPane/LiveFeed/MessageCard')
    assert.equal(rec.code, 'vue:runtime-1')
    assert.equal(rec.origin, '')
    const api = buildErrorRecord({ source: 'api', url: 'https://h.example.test/v1/view/me', trail: 'X/Y' })
    assert.equal(api.path, '/v1/view/me')
  })
})

describe('debugAudience: the gate fails shut', () => {
  it('only the literal boolean true grants', () => {
    assert.equal(diagnosticsGranted({ diagnostics_enabled: true }), true)
    for (const v of [undefined, null, 'true', 1, false]) {
      assert.equal(diagnosticsGranted({ diagnostics_enabled: v }), false, String(v))
    }
    assert.equal(diagnosticsGranted(null), false)
    assert.equal(debugPanelVisibleFor({ hum: 'HUM-1' }), false)
  })

  it('role predicate is exact-match and rejects empty sets', () => {
    assert.equal(canSeeDebugPanel(['operator'], ['operator']), true)
    assert.equal(canSeeDebugPanel(['Operator'], ['operator']), false)
    assert.equal(canSeeDebugPanel([], ['operator']), false)
    assert.equal(canSeeDebugPanel(['operator'], []), false)
  })
})

describe('wiring', () => {
  it('the panel gate reads the session claims, never a query/cookie/storage flag', () => {
    const src = read('src/composables/useErrorJournal.ts')
    assert.ok(src.includes('debugPanelVisibleFor(session.claims'))
    assert.equal(/localStorage|sessionStorage|document\.cookie|route\.query/.test(src), false)
  })

  it('the panel is a v-if, client-only and last in the layout', () => {
    assert.ok(read('src/components/common/DebugPanel.vue').includes('v-if="visible"'))
    const layout = read('src/layouts/default.vue')
    /* SPL-1201: the layout now ALSO gates the (async) panel with an outer
       v-if on the same claim, so its chunk loads only for a granted human.
       The invariants this guard protects — client-only, last in the layout —
       are unchanged; the added gate only strengthens them. */
    assert.ok(/<ClientOnly>\s*<DebugPanel v-if="[^"]+" \/>\s*<\/ClientOnly>\s*<\/div>\s*<\/template>/.test(layout))
  })

  it('the journal plugin hands a Vue error its component trail and phase', () => {
    const src = read('src/plugins/error-journal.client.ts')
    assert.ok(src.includes("nuxtApp.hook('vue:error', (err, instance, info) => {"))
    assert.ok(src.includes('trail: m.vueComponentTrail(instance), code: m.vueErrorInfo(info)'))
    /* its own chunk, never in the initial JS (ci_initial_gzip_kb at its ceiling) */
    assert.ok(src.includes("import('~/utils/vue-error-trail.mjs')"))
    assert.equal(/^import .*vue-error-trail/m.test(src), false)
    /* a chunk that cannot load still records the error */
    assert.ok(src.includes("() => record('vue', err),"))
  })

  it('the journal plugin is client-only and only observes', () => {
    const src = read('src/plugins/error-journal.client.ts')
    assert.ok(src.includes('import.meta.client'))
    assert.equal(/preventDefault|stopPropagation|throw /.test(src.replace(/\/\/.*$/gm, '')), false)
  })

  it('the benign ResizeObserver loop notice is not journaled - exact text, no-error events only (c6994436)', () => {
    const src = read('src/plugins/error-journal.client.ts')
    assert.ok(src.includes("'ResizeObserver loop completed with undelivered notifications.'"))
    assert.ok(src.includes("'ResizeObserver loop limit exceeded'"))
    assert.ok(src.includes('if (!ev.error && BENIGN_WINDOW_ERRORS.includes(String(ev.message || \'\'))) return'))
    /* a thrown Error that merely mentions ResizeObserver is still recorded: no substring match */
    assert.equal(/ResizeObserver\/|\.includes\('ResizeObserver'\)|test\(/.test(src.replace(/\/\/.*$/gm, '')), false)
  })

  /* SPL-1839: through PlainErrorNotice, one plain sentence; the technical part with the Debug pane */
  it('viewer, topic, lobby, channel and live pane errors go through PlainErrorNotice', () => {
    for (const rel of [
      /* `/` and the list beside /t/<id> went with the Topics view (t1
         e4bfddb1); /t/<id> is TopicPane alone, which says its own error */
      'src/components/TopicPane.vue',
      'src/pages/lobby.vue',
      'src/components/MessageFeed.vue',
      'src/components/LiveTopicPane.vue',
    ]) {
      assert.ok(read(rel).includes('<LazyPlainErrorNotice'), rel)
    }
  })

  it('prerendered pages read their query through useSettledQuery', () => {
    const login = read('src/pages/login.vue')
    for (const k of ['redirect', 'tenant', 'auth_error']) {
      assert.ok(login.includes(`useSettledQuery('${k}')`), k)
    }
    assert.equal(/route\.query\.(redirect|tenant|auth_error)/.test(login), false)
    const index = read('src/pages/index.vue')
    assert.ok(index.includes("useSettledQuery('topic')"))
    assert.equal(index.includes('route.query.topic'), false)
  })
})

/* SPL-4523 (rows 1 + 4 of SPL-4419): prd human_events n=100 held 73 rows of
   `api ... TypeError Failed to fetch` (one network drop = one row per request,
   up to 14 a minute) and 3 rows inside 1 ms carrying ONE error_id (the same
   Error re-journaled by channel, topic and promise). One failure, one record. */
describe('errorJournal: one failure is recorded once', () => {
  beforeEach(() => resetErrorJournal())
  const drop = () => new TypeError('Failed to fetch')
  const T0 = Date.parse('2026-10-29T09:35:08Z')

  it('ten transport TypeErrors within 1 s give 1 record with count 10', () => {
    for (let i = 0; i < 10; i++) {
      noteError({ source: 'api', method: 'GET', url: `/v1/view/p${i}`, error: drop() }, { ...CLIENT, now: T0 + i * 100 })
    }
    const all = getErrors()
    assert.equal(all.length, 1)
    assert.equal(all[0].count, 10)
    assert.equal(all[0].path, '/v1/view/p0')
  })

  it('a drop still unanswered keeps one record; one after a 30 s quiet starts a new one', () => {
    assert.equal(TRANSPORT_COALESCE_MS, 30_000)
    for (let i = 0; i < 5; i++) noteError({ source: 'api', url: '/v1/view/topics', error: drop() }, { ...CLIENT, now: T0 + i * 20_000 })
    assert.equal(getErrors().length, 1)
    assert.equal(getErrors()[0].count, 5)
    noteError({ source: 'api', url: '/v1/view/topics', error: drop() }, { ...CLIENT, now: T0 + 4 * 20_000 + TRANSPORT_COALESCE_MS + 1 })
    assert.deepEqual(getErrors().map((r) => r.count), [5, 1])
  })

  it('a status-less TypeError with a different message after a drop keeps its own record', () => {
    for (let i = 0; i < 10; i++) noteError({ source: 'api', method: 'GET', url: `/v1/view/p${i}`, error: drop() }, { ...CLIENT, now: T0 + i * 100 })
    const bug = new TypeError("Failed to execute 'fetch' on 'Window': Invalid name")
    noteError({ source: 'api', method: 'POST', url: '/v1/send', error: bug }, { ...CLIENT, now: T0 + 1_100 })
    const all = getErrors()
    assert.equal(all.length, 2)
    assert.deepEqual(all.map((r) => r.count), [10, 1])
    assert.equal(all[1].path, '/v1/send')
    assert.match(all[1].message, /Invalid name/)
  })

  it('a merged drop keeps the first seq (the shipper and the snackbar take it once) and quotes its id', () => {
    const first = noteError({ source: 'api', url: '/a', error: drop() }, { ...CLIENT, now: T0 })
    const e2 = drop()
    const again = noteError({ source: 'api', url: '/b', error: e2 }, { ...CLIENT, now: T0 + 10 })
    assert.equal(again.seq, first.seq)
    assert.equal(again.errorId, first.errorId)
    assert.equal(extractErrorId(e2), first.errorId)
  })

  it('noteError twice with one Error object gives 1 record (count 2)', () => {
    const err = Object.assign(new Error('a view token or a member session is required'), { status: 401 })
    noteError({ source: 'channel', error: err }, CLIENT)
    noteError({ source: 'topic', error: err }, CLIENT)
    const all = getErrors()
    assert.equal(all.length, 1)
    assert.equal(all[0].count, 2)
    assert.equal(all[0].source, 'channel')
  })

  it('distinct real errors are each recorded', () => {
    const a = Object.assign(new Error('topic load failed'), { status: 401 })
    const b = Object.assign(new Error('topic load failed'), { status: 401 })
    noteError({ source: 'topic', error: a }, CLIENT)
    noteError({ source: 'topic', error: b }, CLIENT)
    noteError({ source: 'api', method: 'GET', url: '/v1/view/topics', status: 502 }, CLIENT)
    noteError({ source: 'api', method: 'GET', url: '/v1/view/topics', status: 502 }, CLIENT)
    noteError({ source: 'viewer', message: 'm1' }, CLIENT)
    noteError({ source: 'viewer', message: 'm2' }, CLIENT)
    noteError({ source: 'omnibox-send', error: new TypeError('x is not a function') }, CLIENT)
    noteError({ source: 'api', url: '/v1/view/topics', error: drop() }, CLIENT)
    const all = getErrors()
    assert.equal(all.length, 8)
    assert.equal(new Set(all.map((r) => r.errorId)).size, 8)
    assert.deepEqual(all.map((r) => r.count), [1, 1, 1, 1, 1, 1, 1, 1])
  })

  it('after Clear the same stamped error is recorded again', () => {
    const err = new Error('hub down')
    noteError({ source: 'viewer', error: err }, CLIENT)
    clearErrors()
    noteError({ source: 'viewer', error: err }, CLIENT)
    assert.equal(getErrors().length, 1)
    assert.equal(getErrors()[0].count, 1)
  })

  it('the clipboard text says how many times a record was seen', () => {
    for (let i = 0; i < 3; i++) noteError({ source: 'api', url: '/v1/view/topics', error: drop() }, { ...CLIENT, now: T0 + i })
    assert.match(formatRecords(getErrors()), /\n {2}count: {2}3 \(last /)
  })
})
