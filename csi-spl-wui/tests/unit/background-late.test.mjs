// SPL-9495 (spec 027 row B2-1): the calendar reminders, the event-log
// shipper, the real-user timing collector and session recover start from ONE
// late chunk (src/utils/background-late.ts), asked by the plugin
// plugins/background-late.client.ts once the app is ready. These cases run
// that module with its Nuxt imports stubbed and check each part still does
// its work: a reminder timer starts on sign-in, an error noted BEFORE the
// chunk arrived is shipped, a sample carries the session's credentials as
// they are at send time (SPL-4517), a failed probe asks again. The last
// cases keep the bodies out of the initial chunk.
// Control: on origin/master 055fa3fd5a src/utils/background-late.ts does not
// exist, the four plugins do, and every case below fails.
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import { nextTick, reactive, watch } from 'vue'
import { getErrors, noteError, resetErrorJournal } from '../../src/composables/errorJournal.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const LATE = 'src/utils/background-late.ts'
const STUB = 'src/plugins/background-late.client.ts'
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const fileUrl = (rel) => pathToFileURL(join(WUI, rel)).href
const dataUrl = (js) => 'data:text/javascript,' + encodeURIComponent(js).replace(/'/g, '%27')
const tsUrl = (rel) => dataUrl(ts.transpileModule(read(rel), { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText)
/* a module whose named exports are read from globalThis.__bg at call time */
const stubUrl = (...names) => dataUrl(names.map((n) => `export const ${n} = (...a) => globalThis.__bg.${n}(...a)`).join('\n'))

const chunkReloadUrl = tsUrl('src/utils/chunk-reload.ts')
const SPECS = {
  '@/composables/errorJournal.mjs': fileUrl('src/composables/errorJournal.mjs'),
  '~/stores/session': stubUrl('useSessionStore'),
  '~/composables/useSpoolApi': stubUrl('useSpoolApi'),
  '~/composables/useAuthClient': stubUrl('useAuthBase'),
  '~/composables/useBuildWatch': stubUrl('useBuildWatch'),
  '~/utils/doc-path-install': stubUrl('bootDocPaths'),
  '~/utils/pwa-shell-watch': stubUrl('watchShellBuild'),
  '~/utils/perf-idle.mjs': fileUrl('src/utils/perf-idle.mjs'),
  '~/utils/session-recover.mjs': fileUrl('src/utils/session-recover.mjs'),
  '~/utils/chunk-reload': chunkReloadUrl,
  '~/utils/calendar-reminder-timer': stubUrl('createReminderTimer'),
  '~/utils/event-log.mjs': fileUrl('src/utils/event-log.mjs'),
  '~/utils/perf-rum.mjs': stubUrl('startPerfRum'),
}

/** A fresh instance of the late module, every import resolved through SPECS. */
async function loadLate() {
  const js = ts.transpileModule(read(LATE), { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
  const linked = js.replace(/(\bfrom\s*|\bimport\s*\(\s*)(['"])([^'"]+)\2/g, (_, head, q, spec) => {
    assert.ok(SPECS[spec], `unmapped import ${spec}`)
    return head + q + SPECS[spec] + q
  })
  return import(dataUrl(linked + `\n// ${Math.random()}`))
}

const settle = (ms = 20) => new Promise((r) => setTimeout(r, ms))
let bg
let session
let api
let pub

beforeEach(() => {
  resetErrorJournal()
  session = reactive({ state: 'loading', probes: 0, probe() { this.probes++; return Promise.resolve() } })
  api = { mock: false, base: 'https://hub.example.test', token: '', credentials: 'omit' }
  pub = { perfRum: '1', appVersion: 'v9.9.9', perfSampleRate: '1' }
  const fetches = []
  bg = {
    fetches,
    timers: [],
    rum: [],
    useSessionStore: () => session,
    useSpoolApi: () => api,
    useAuthBase: () => 'https://hub.example.test',
    createReminderTimer: (app, a) => {
      const t = { app, api: a, starts: 0, stops: 0, start() { this.starts++ }, stop() { this.stops++ } }
      bg.timers.push(t)
      return t
    },
    startPerfRum: (opts) => { bg.rum.push(opts) },
    docs: [],
    bootDocPaths: (app) => { bg.docs.push(app) },
    useBuildWatch: () => ({ value: { running: 'abc' } }),
    watchShellBuild: () => {},
  }
  const win = new EventTarget()
  const doc = new EventTarget()
  doc.visibilityState = 'visible'
  doc.readyState = 'complete'
  doc.head = { links: [], appendChild(l) { this.links.push(l) } }
  doc.querySelector = (sel) => (sel === 'link[rel="manifest"]' ? doc.head.links.find((l) => l.rel === 'manifest') || null : null)
  doc.createElement = () => ({})
  /* node 20 has no navigator; this one has no service worker */
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: {} })
  Object.assign(globalThis, {
    __bg: bg,
    watch,
    useRuntimeConfig: () => ({ public: pub, app: { buildId: 'b1' } }),
    window: win,
    document: doc,
    requestIdleCallback: (fn) => setTimeout(fn, 0),
    fetch: (url, opts) => { fetches.push({ url: String(url), opts }); return Promise.resolve({ ok: true, status: 202, json: () => Promise.resolve({}) }) },
  })
  win.addEventListener = win.addEventListener.bind(win)
})

describe('background-late: each part still does its work', () => {
  it('calendar reminders: the timer starts on sign-in and stops on sign-out', async () => {
    const m = await loadLate()
    m.startBackground({ vueApp: { app: 1 } })
    await settle()
    assert.equal(bg.timers.length, 0, 'no timer before the session is in')
    session.state = 'in'
    await nextTick()
    await settle()
    assert.equal(bg.timers.length, 1)
    assert.equal(bg.timers[0].starts, 1)
    assert.deepEqual(bg.timers[0].app, { app: 1 }, 'the timer gets the app (its pop-up mounts with its context)')
    session.state = 'out'
    await nextTick()
    await settle()
    assert.equal(bg.timers[0].stops, 1)
  })

  it('calendar reminders: the mock tenant starts at once', async () => {
    api.mock = true
    const m = await loadLate()
    m.startBackground({ vueApp: {} })
    await settle()
    assert.equal(bg.timers.length, 1)
    assert.equal(bg.timers[0].starts, 1)
  })

  it('event log: an error noted BEFORE the chunk arrived is shipped once signed in', async () => {
    noteError({ source: 'window', message: 'boom before the late chunk', name: 'Error' })
    assert.equal(getErrors().length, 1)
    const m = await loadLate()
    m.startBackground({ vueApp: {} })
    await settle()
    session.state = 'in'
    await nextTick()
    await settle(50)
    const posts = bg.fetches.filter((f) => f.url.endsWith('/api/v1/auth/events') && f.opts?.method === 'POST')
    assert.equal(posts.length, 1, JSON.stringify(bg.fetches.map((f) => f.url)))
    assert.match(String(posts[0].opts.body), /boom before the late chunk/)
  })

  it('RUM: a sample goes to /v1/perf/samples with the credentials of send time (SPL-4517)', async () => {
    const m = await loadLate()
    m.startBackground({ vueApp: {} })
    await settle(50)
    assert.equal(bg.rum.length, 1)
    const opts = bg.rum[0]
    assert.equal(opts.url, 'https://hub.example.test/v1/perf/samples')
    assert.equal(opts.build, 'v9.9.9')
    assert.equal(opts.credentials(), 'omit')
    api.credentials = 'include'
    assert.equal(opts.credentials(), 'include', 'a getter, read at each send: the sign-in sets the session door after start')
    assert.equal(opts.ready(), false)
    session.state = 'in'
    assert.equal(opts.ready(), true)
  })

  it('RUM: off unless cnf turns it on', async () => {
    pub.perfRum = '0'
    const m = await loadLate()
    m.startBackground({ vueApp: {} })
    await settle(50)
    assert.equal(bg.rum.length, 0)
  })

  it('session recover: a failed probe asks again when the network is back; the mock tenant has none', async () => {
    const m = await loadLate()
    m.startBackground({ vueApp: {} })
    session.state = 'unknown'
    await nextTick()
    window.dispatchEvent(new Event('online'))
    assert.equal(session.probes, 1)
    api.mock = true
    const again = await loadLate()
    const before = session.probes
    again.startBackground({ vueApp: {} })
    window.dispatchEvent(new Event('online'))
    assert.equal(session.probes, before + 1, 'only the first, real-tenant instance listens')
    session.state = 'in'
    await nextTick()
  })

  it('doc path links and the PWA manifest start from the same chunk', async () => {
    const nuxtApp = { vueApp: {} }
    const m = await loadLate()
    m.startBackground(nuxtApp)
    await settle()
    assert.equal(bg.docs.filter((a) => a === nuxtApp).length, 1, 'bootDocPaths gets the nuxtApp, once')
    assert.equal(document.head.links.filter((l) => l.rel === 'manifest' && l.href === '/manifest.webmanifest').length, 1)
  })
})

describe('background-late: the bodies are out of the initial chunk', () => {
  it('the four plugins are gone; the one plugin is a stub that asks the late chunk after onNuxtReady', () => {
    for (const f of ['calendar-reminders', 'event-log', 'perf-rum', 'session-recover']) {
      assert.equal(existsSync(join(WUI, `src/plugins/${f}.client.ts`)), false, f)
    }
    const stub = read(STUB)
    assert.match(stub, /onNuxtReady\(\(\) => \{\s*void quietChunk\(import\('~\/utils\/background-late'\)\)/)
    assert.ok(stub.split('\n').length <= 20, 'the stub stays a stub')
  })

  it('nothing imports the late chunk statically, so it never joins the initial chunk', () => {
    const hits = []
    const walk = (dir) => {
      for (const e of readdirSync(join(WUI, dir), { withFileTypes: true })) {
        const rel = `${dir}/${e.name}`
        if (e.isDirectory()) walk(rel)
        else if (/\.(ts|mjs|vue)$/.test(e.name) && /^import [^\n]*background-late['"]/m.test(read(rel))) hits.push(rel)
      }
    }
    walk('src')
    assert.deepEqual(hits, [])
  })

  it('the late chunk loads its own children lazily, every one through quietChunk', () => {
    const src = read(LATE)
    for (const m of ['calendar-reminder-timer', 'event-log.mjs', 'perf-rum.mjs']) {
      assert.doesNotMatch(src, new RegExp(`^import (?!type )[^\\n]*${m.replace('.', '\\.')}`, 'm'), m)
      assert.match(src, new RegExp(`quietChunk\\(import\\('~/utils/${m.replace('.', '\\.')}'\\)\\)`), m)
    }
  })

  // The built bundle, when there is one (wf 10 wui-generate, or a local
  // `pnpm run generate`): the entry chunk of 200.html holds none of the
  // bodies. Strings only the bodies carry: terser keeps property names.
  const PUB = process.env.WUI_PUBLIC_DIR || join(WUI, '.output/public')
  const html = existsSync(join(PUB, '200.html')) ? readFileSync(join(PUB, '200.html'), 'utf8') : ''
  const entry = (html.match(/<script[^>]*src="\/_nuxt\/([^"]+\.js)"/) || [])[1]
  it('the built entry chunk holds none of the bodies', { skip: entry ? false : 'no generated bundle' }, () => {
    const code = readFileSync(join(PUB, '_nuxt', entry), 'utf8')
    for (const s of ['/v1/perf/samples', 'sessionChanged', 'createReminderTimer', 'bootDocPaths']) {
      assert.equal(code.includes(s), false, `${s} in ${entry}`)
    }
  })
})
