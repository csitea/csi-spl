// SPL-9495 (spec 027 row B2-1): the calendar reminders, the event-log
// shipper, the real-user timing collector, doc path links, commit links and
// issue links start from ONE late chunk (src/utils/background-late.ts),
// asked by the plugin plugins/background-late.client.ts once the app is
// ready. These cases run that module with its Nuxt imports stubbed and check
// each part still does its work: a reminder timer starts on sign-in and stops
// on sign-out, an error noted BEFORE the chunk arrived is shipped, a sample
// carries the session's credentials as they are at send time (SPL-4517), a
// commit hash and an issue key link. A throw in one part starts the others.
// What repairs a broken page (session recover, the service worker's
// stale-shell check) is NOT in it: with the late chunk failing, both still
// work. The last cases keep the bodies out of the initial chunk.
// Controls: on origin/master 0ce2fdd5ab src/utils/background-late.ts does not
// exist and every case of the first two blocks fails; on c1cc0fef1f (round 1)
// "with the late chunk failing" and "one part throws" fail.
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import { nextTick, reactive, shallowRef, watch } from 'vue'
import { getErrors, noteError, resetErrorJournal } from '../../src/composables/errorJournal.mjs'
import { activeCommitLinker, setCommitLinkProvider } from '../../src/utils/commit-link-hook.mjs'
import { activeIssueLinker, setIssueLinkProvider } from '../../src/utils/issue-link-hook.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const LATE = 'src/utils/background-late.ts'
const STUB = 'src/plugins/background-late.client.ts'
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const fileUrl = (rel) => pathToFileURL(join(WUI, rel)).href
const dataUrl = (js) => 'data:text/javascript,' + encodeURIComponent(js).replace(/'/g, '%27')
const transpile = (rel) => ts.transpileModule(read(rel), { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
/* a module whose named exports are read from globalThis.__bg at call time */
const stubUrl = (...names) => dataUrl(names.map((n) => `export const ${n} = (...a) => globalThis.__bg.${n}(...a)`).join('\n'))
/* a chunk that does not load: its import rejects, as a stale tab's does */
const GONE = dataUrl('throw new TypeError("Failed to fetch dynamically imported module")')

const chunkReloadUrl = dataUrl(transpile('src/utils/chunk-reload.ts'))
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
  '~/utils/hidden-cards-sweep': stubUrl('startHiddenCardsSweep'),
  '~/utils/event-log.mjs': fileUrl('src/utils/event-log.mjs'),
  '~/utils/perf-rum.mjs': stubUrl('startPerfRum'),
  '~/utils/commit-link-hook.mjs': fileUrl('src/utils/commit-link-hook.mjs'),
  '~/utils/issue-link-hook.mjs': fileUrl('src/utils/issue-link-hook.mjs'),
  '~/utils/commit-links': stubUrl('commitLinker'),
  '~/utils/issue-links-install': stubUrl('installIssueLinks'),
  '~/utils/background-late': stubUrl('startBackground'),
}

/** A fresh instance of a source module, every import resolved through specs. */
async function load(rel, specs = SPECS) {
  const linked = transpile(rel).replace(/(\bfrom\s*|\bimport\s*\(\s*)(['"])([^'"]+)\2/g, (_, head, q, spec) => {
    assert.ok(specs[spec], `unmapped import ${spec} in ${rel}`)
    return head + q + specs[spec] + q
  })
  return import(dataUrl(linked + `\n// ${Math.random()}`))
}
const loadLate = () => load(LATE)

const settle = (ms = 20) => new Promise((r) => setTimeout(r, ms))
let bg
let session
let api
let pub
let ready

beforeEach(() => {
  resetErrorJournal()
  setCommitLinkProvider(null)
  setIssueLinkProvider(null)
  session = reactive({ state: 'loading', probes: 0, probe() { this.probes++; return Promise.resolve() } })
  api = { mock: false, base: 'https://hub.example.test', token: '', credentials: 'omit' }
  pub = { perfRum: '1', appVersion: 'v9.9.9', perfSampleRate: '1', repoWebUrl: 'https://git.example.test/r', repoCommitPath: '/commit/' }
  ready = []
  const fetches = []
  bg = {
    fetches,
    timers: [],
    rum: [],
    docs: [],
    sweeps: 0,
    startHiddenCardsSweep: () => { bg.sweeps += 1 },
    shell: [],
    useSessionStore: () => session,
    useSpoolApi: () => api,
    useAuthBase: () => 'https://hub.example.test',
    createReminderTimer: (app, a) => {
      const t = { app, api: a, starts: 0, stops: 0, start() { this.starts++ }, stop() { this.stops++ } }
      bg.timers.push(t)
      return t
    },
    startPerfRum: (opts) => { bg.rum.push(opts) },
    bootDocPaths: (app) => { bg.docs.push(app) },
    commitLinker: (url, path) => ({ url, path, blocks: (b) => b, markdown: (s) => s }),
    installIssueLinks: (ref) => { bg.issueRef = ref; ref.value = { blocks: (b) => b, markdown: (s) => s, inline: (t) => t } },
    useBuildWatch: () => ({ value: { running: 'abc' } }),
    watchShellBuild: (own, build) => { bg.shell.push({ own, build }) },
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
    shallowRef,
    useRuntimeConfig: () => ({ public: pub, app: { buildId: 'b1' } }),
    defineNuxtPlugin: (fn) => fn,
    onNuxtReady: (fn) => { ready.push(fn) },
    window: win,
    document: doc,
    addEventListener: win.addEventListener.bind(win),
    requestIdleCallback: (fn) => setTimeout(fn, 0),
    fetch: (url, opts) => { fetches.push({ url: String(url), opts }); return Promise.resolve({ ok: true, status: 202, json: () => Promise.resolve({}) }) },
  })
})

/* a nuxtApp whose runWithContext says whether a call ran inside it */
function fakeNuxtApp() {
  const app = { vueApp: { app: 1 }, inContext: false, runWithContext(fn) { app.inContext = true; try { return fn() } finally { app.inContext = false } } }
  return app
}

describe('background-late: each part still does its work', () => {
  it('calendar reminders: the timer starts on sign-in and stops on sign-out', async () => {
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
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

  it("calendar reminders: an 'out' while the timer chunk still loads stops the timer once it is made", async () => {
    let release
    const gate = new Promise((r) => { release = r })
    const made = bg.createReminderTimer
    const m = await load(LATE, { ...SPECS, '~/utils/calendar-reminder-timer': dataUrl('await globalThis.__bg.gate\nexport const createReminderTimer = (...a) => globalThis.__bg.made(...a)') })
    bg.gate = gate
    bg.made = made
    m.startBackground(fakeNuxtApp())
    session.state = 'in'
    await nextTick()
    session.state = 'out'
    await nextTick()
    assert.equal(bg.timers.length, 0, 'the chunk is still loading')
    release()
    await settle()
    assert.equal(bg.timers.length, 1)
    assert.equal(bg.timers[0].starts, 1)
    assert.equal(bg.timers[0].stops, 1, 'the sign-out that came first is not lost')
  })

  it('calendar reminders: the mock tenant starts at once', async () => {
    api.mock = true
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
    await settle()
    assert.equal(bg.timers.length, 1)
    assert.equal(bg.timers[0].starts, 1)
  })

  it('event log: an error noted BEFORE the chunk arrived is shipped once signed in', async () => {
    noteError({ source: 'window', message: 'boom before the late chunk', name: 'Error' })
    assert.equal(getErrors().length, 1)
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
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
    m.startBackground(fakeNuxtApp())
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
    m.startBackground(fakeNuxtApp())
    await settle(50)
    assert.equal(bg.rum.length, 0)
  })

  it('doc path links: bootDocPaths gets the nuxtApp, once', async () => {
    const nuxtApp = fakeNuxtApp()
    const m = await loadLate()
    m.startBackground(nuxtApp)
    await settle()
    assert.equal(bg.docs.filter((a) => a === nuxtApp).length, 1)
  })

  it('hide marks (SPL-10430): their clean-up starts, once', async () => {
    ;(await loadLate()).startBackground(fakeNuxtApp())
    await settle()
    assert.equal(bg.sweeps, 1)
  })

  it('commit links: a hash links once the chunk is in, and the render that came first re-runs', async () => {
    let renders = 0
    const stop = watch(() => { renders++; return activeCommitLinker() }, () => {}, { immediate: true })
    assert.equal(activeCommitLinker(), null)
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
    await settle()
    const l = activeCommitLinker()
    assert.equal(l?.url, 'https://git.example.test/r')
    assert.equal(l?.path, '/commit/')
    await nextTick()
    assert.equal(renders, 2, 'the provider is a ref: a body rendered before the chunk re-renders')
    stop()
  })

  it('commit links: either cnf value unset loads nothing', async () => {
    pub.repoCommitPath = ''
    bg.commitLinker = () => assert.fail('no chunk asked')
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
    await settle()
    assert.equal(activeCommitLinker(), null)
  })

  it('issue links: the install runs in the app context and its ref feeds the provider', async () => {
    const nuxtApp = fakeNuxtApp()
    let inContext = null
    const install = bg.installIssueLinks
    bg.installIssueLinks = (ref) => { inContext = nuxtApp.inContext; install(ref) }
    const m = await loadLate()
    m.startBackground(nuxtApp)
    await settle()
    assert.equal(inContext, true, 'useLocalePath and the stores need the context after the await')
    assert.equal(typeof activeIssueLinker()?.inline, 'function')
    bg.issueRef.value = null
    assert.equal(activeIssueLinker(), null, 'sign-out clears it through the same ref')
  })
})

describe('background-late: one part throwing, or the chunk failing', () => {
  it('one part throws: it is noted, every other part starts', async () => {
    bg.useAuthBase = () => { throw new Error('no auth base in this window') }
    const m = await loadLate()
    m.startBackground(fakeNuxtApp())
    session.state = 'in'
    await nextTick()
    await settle(50)
    assert.equal(bg.docs.length, 1, 'doc path links')
    assert.ok(activeCommitLinker(), 'commit links')
    assert.ok(activeIssueLinker(), 'issue links')
    assert.equal(bg.timers[0]?.starts, 1, 'calendar reminders')
    assert.equal(bg.rum.length, 1, 'perf rum')
    const rec = getErrors().find((r) => r.source === 'background')
    assert.ok(rec, JSON.stringify(getErrors()))
    assert.equal(rec.name, 'event-log')
    assert.match(String(rec.message), /no auth base/)
  })

  it('with the late chunk failing, session recover still asks again and the stale-shell check still runs', async () => {
    const swReg = []
    Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { serviceWorker: { register: (...a) => { swReg.push(a); return Promise.resolve() } } } })
    const plugins = []
    for (const rel of [STUB, 'src/plugins/session-recover.client.ts', 'src/plugins/pwa.client.ts']) {
      plugins.push((await load(rel, { ...SPECS, '~/utils/background-late': GONE })).default)
    }
    const nuxtApp = fakeNuxtApp()
    for (const p of plugins) p(nuxtApp)
    session.state = 'unknown'
    await nextTick()
    for (const f of ready) f()
    await settle()
    window.dispatchEvent(new Event('online'))
    assert.equal(session.probes, 1, 'the failed probe asks again when the network is back')
    assert.equal(swReg.length, 1, 'the service worker registers')
    assert.deepEqual(bg.shell.map((s) => s.own), ['b1'], 'the stale-shell check starts with its own build')
    assert.equal(document.head.links.filter((l) => l.rel === 'manifest').length, 1, 'the manifest is linked')
    assert.equal(bg.timers.length + bg.docs.length + bg.rum.length, 0, 'nothing of the late chunk ran')
    assert.equal(getErrors().length, 0, 'the failed late chunk notes nothing')
    /* settled: the backoff timer stops, the run can end */
    session.state = 'in'
    await nextTick()
  })
})

describe('background-late: the stub plugin', () => {
  it('asks the late chunk after onNuxtReady and starts it inside the app context', async () => {
    let seen = null
    bg.startBackground = (app) => { seen = { app, inContext: nuxtApp.inContext } }
    const nuxtApp = fakeNuxtApp()
    const plugin = (await load(STUB)).default
    plugin(nuxtApp)
    await settle()
    assert.equal(seen, null, 'nothing before the app is ready')
    assert.equal(ready.length, 1)
    ready[0]()
    await settle()
    assert.deepEqual(seen, { app: nuxtApp, inContext: true })
  })
})

describe('background-late: the bodies are out of the initial chunk', () => {
  const MOVED_PLUGINS = ['calendar-reminders', 'event-log', 'perf-rum', 'doc-path-links', 'commit-links', 'issue-links']
  const CHILDREN = ['calendar-reminder-timer', 'event-log.mjs', 'perf-rum.mjs', 'doc-path-install', 'commit-links', 'issue-links-install']

  it('the moved plugins are gone, the page-repairing ones stay; the one plugin is a stub', () => {
    for (const f of MOVED_PLUGINS) assert.equal(existsSync(join(WUI, `src/plugins/${f}.client.ts`)), false, f)
    for (const f of ['session-recover', 'pwa', 'build-watch']) assert.equal(existsSync(join(WUI, `src/plugins/${f}.client.ts`)), true, f)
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

  it('the late chunk loads every child lazily, each through quietChunk', () => {
    const src = read(LATE)
    for (const m of CHILDREN) {
      const re = m.replace('.', '\\.')
      assert.doesNotMatch(src, new RegExp(`^import (?!type )[^\\n]*['"]~/utils/${re}['"]`, 'm'), m)
      assert.match(src, new RegExp(`quietChunk\\(import\\('~/utils/${re}'\\)\\)`), m)
    }
  })

  // The built bundle, when there is one (wf 10 wui-generate, or a local
  // `pnpm run generate`): the entry chunk of 200.html holds none of the
  // bodies. One string per moved body, each in origin/master's entry chunk
  // (0ce2fdd5ab, wf 10 env): terser keeps these property names.
  const PUB = process.env.WUI_PUBLIC_DIR || join(WUI, '.output/public')
  const html = existsSync(join(PUB, '200.html')) ? readFileSync(join(PUB, '200.html'), 'utf8') : ''
  const entry = (html.match(/<script[^>]*src="\/_nuxt\/([^"]+\.js)"/) || [])[1]
  it('the built entry chunk holds none of the bodies', { skip: entry ? false : 'no generated bundle' }, () => {
    const code = readFileSync(join(PUB, '_nuxt', entry), 'utf8')
    for (const s of ['/v1/perf/samples', 'sessionChanged', 'createReminderTimer', 'bootDocPaths', 'commitLinker', 'installIssueLinks']) {
      assert.equal(code.includes(s), false, `${s} in ${entry}`)
    }
  })
})
