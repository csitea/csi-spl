// SPL-7577: the channel Properties dialog, the operator console and the
// release notes keep their words in the second catalogue
// (src/utils/i18n-first-screen.mjs ON_DEMAND_COMPONENTS), so each must wait
// for it before it shows. Each gates on te() of a key only it quotes: a key a
// first-screen file names stays in the core catalogue and holds at first
// paint, and the view opens on raw keys (g-029 R7 on 2341534169, en + fi).
// SPL-7598: the Move to workspace dialog the same way (its gate was a key
// ChannelSidebar quoted, so it stayed in core).
//
// With the second catalogue HELD (its chunks paused, never answered), in en
// and fi:
//   1 the first screen shows no key (control: the hold bit, a chunk is held)
//   2 the release notes opened from the version card show no key
//   3 the channel Properties opened from a row menu show no key
//   4 the Move to workspace dialog opened from a row menu shows no key
//   5 the operator console opened from the rail shows no key
// Then the held chunks are released:
//   6 the operator console renders, with no key
//   7 the Move to workspace dialog renders its plan, with no key
// p26-01: Act as, the search panel, the channel Delete confirm and the
// command palette the same way, on a second held page:
//   8 the first screen is up and a chunk is held
//   9 Delete channel from a row menu shows no key
//  10 Act as from the avatar menu shows no key
//  11 a search from the top bar shows no key (the store opened the panel)
//  12 the palette from its key shows no key
//  13 released: the four render, with no key
// and on a third, a cold load of an old /search?q= link:
//  14 past the boot's bound the home page renders, with no panel and no key
//  15 released: the panel opens on its own with its results, with no key
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/on-demand-words-wait.test.mjs
// A build without the split (`nuxt dev`) has nothing to hold: it is skipped.
import { createRequire } from 'node:module'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { OPERATOR_MOCK_KEY } from '../../src/utils/operator-console.mjs'
import { MOVE_MOCK_KEY } from '../../src/utils/channel-workspace-move.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const LOCALES = ['en', 'fi']
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* the second catalogue's chunks: they hold two namespaces core has none of (as tests/e2e/i18n-split.test.mjs) */
const catalogue = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
const NAMESPACES = Object.keys(catalogue)
const SPLIT = join(WUI, 'i18n/.split')
const split = existsSync(join(SPLIT, 'en.json'))
const nested = new Set()
const walkKeys = (o) => { for (const [k, v] of Object.entries(o)) if (v && typeof v === 'object') { for (const c of Object.keys(v)) nested.add(c); walkKeys(v) } }
walkKeys(catalogue)
const coreNs = split ? Object.keys(JSON.parse(readFileSync(join(SPLIT, 'en.json'), 'utf8'))) : []
const markerNs = NAMESPACES.filter((n) => !coreNs.includes(n) && !nested.has(n) && /^[a-z_]+$/.test(n))
const isMoreChunk = (body) => markerNs.filter((n) => new RegExp(`(?:^|[{,])["']?${n}["']?:\\{`).test(body)).length >= 2

/** Key-shaped strings in the page's visible text and its labels. */
const keysShown = (p) => p.evaluate((namespaces) => {
  const re = new RegExp(`(?:^|[^\\w./-])((?:${namespaces.join('|')})\\.[a-z0-9_]+(?:\\.[a-z0-9_]+)*)(?![\\w/-])`, 'g')
  const texts = [document.body.innerText]
  for (const el of document.querySelectorAll('[aria-label],[title],[placeholder]')) {
    for (const a of ['aria-label', 'title', 'placeholder']) {
      const v = el.getAttribute(a)
      if (v) texts.push(v)
    }
  }
  const found = new Set()
  for (const t of texts) for (const m of t.matchAll(re)) found.add(m[1])
  return [...found].slice(0, 12)
}, NAMESPACES)

const click = (p, sel) => p.evaluate((sel) => {
  const e = [...document.querySelectorAll(sel)].find((x) => x.getBoundingClientRect().width > 0)
  if (!e) return false
  e.click()
  return true
}, sel)
const shown = (p, sel, timeout = 5000) => p.waitForSelector(sel, { visible: true, timeout }).then(() => true, () => false)
const prefix = (code) => (code === 'en' ? '' : `/${code}`)
/* the hub's answers for the Move to workspace probe and plan (as tests/e2e/channel-workspace-move.test.mjs) */
const MOVE_FIXTURE = JSON.stringify({
  targets: [{ slug: 'beta', name: 'Beta' }],
  plan: { counts: { messages: 3 }, seats: [], mentions: [], members_lost: [], kept: [], refuse: [], shared_files: [], blocked: [] },
})

/** A page whose second-catalogue chunks are paused until release(). */
async function heldPage(browser) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const s = await p.createCDPSession()
  const held = []
  let releasing = false
  await s.send('Fetch.enable', { patterns: [{ urlPattern: '*/_nuxt/*.js', requestStage: 'Response' }] })
  s.on('Fetch.requestPaused', async (e) => {
    try {
      const { body, base64Encoded } = await s.send('Fetch.getResponseBody', { requestId: e.requestId })
      const text = base64Encoded ? Buffer.from(body, 'base64').toString('utf8') : body
      if (!releasing && isMoreChunk(text)) held.push(e.requestId)
      else await s.send('Fetch.continueRequest', { requestId: e.requestId })
    } catch {
      await s.send('Fetch.continueRequest', { requestId: e.requestId }).catch(() => {})
    }
  })
  const release = async () => {
    releasing = true
    for (const id of held.splice(0)) await s.send('Fetch.continueRequest', { requestId: id }).catch(() => {})
  }
  await p.setViewport({ width: 1440, height: 900 })
  return { p, ctx, held, release }
}

const server = await startServer()
const browser = await launch()
try {
  if (!split) console.log('-- not a split build (i18n/.split absent): nothing to hold, skipped')
  for (const code of split ? LOCALES : []) {
    console.log(`-- ${code}, second catalogue held`)
    const { p, ctx, held, release } = await heldPage(browser)
    try {
      await p.goto(server.base + prefix(code) + '/lobby', { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      await p.evaluate((opKey, moveKey, move) => {
        localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
        localStorage.setItem(opKey, '1')
        localStorage.setItem(moveKey, move)
      }, OPERATOR_MOCK_KEY, MOVE_MOCK_KEY, MOVE_FIXTURE)
      await p.reload({ waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      const up = await shown(p, '[data-testid=operator-console-open]', NAV_TIMEOUT)
      for (let i = 0; i < 40 && !held.length; i++) await sleep(250) // the idle load asked, and is held
      ok(`${code} 1 the first screen shows no key while the second catalogue is held`, up && held.length > 0 && !(await keysShown(p)).length, { up, held: held.length, keys: await keysShown(p) })

      await click(p, '[data-test=app-version-wrap]')
      await shown(p, '[data-test=app-version-notes]', 3000)
      await click(p, '[data-test=app-version-notes]')
      await sleep(1000)
      ok(`${code} 2 the release notes show no key before their words arrive`, !(await keysShown(p)).length, await keysShown(p))
      await p.keyboard.press('Escape')

      const made = await p.evaluate(async (name) => {
        const ch = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('channel')
        const row = ch ? await ch.createChannel(name) : null
        return String(row?.channel_id || '')
      }, `spl-7577-${code}`)
      await click(p, '[data-testid=sidebar-tab-channels]')
      await shown(p, `[data-testid=sidebar-row-menu][data-menu-id="ch:${made}"]`)
      await click(p, `[data-testid=sidebar-row-menu][data-menu-id="ch:${made}"]`)
      const item = await shown(p, '[data-testid=sidebar-row-menu-properties]')
      await click(p, '[data-testid=sidebar-row-menu-properties]')
      await sleep(1000)
      ok(`${code} 3 the channel Properties show no key before their words arrive`, Boolean(made) && item && !(await keysShown(p)).length, { made, item, keys: await keysShown(p) })
      await p.keyboard.press('Escape')

      await click(p, `[data-testid=sidebar-row-menu][data-menu-id="ch:${made}"]`)
      const move = await shown(p, '[data-testid=sidebar-row-menu-move-workspace]')
      await click(p, '[data-testid=sidebar-row-menu-move-workspace]')
      await sleep(1000)
      ok(`${code} 4 the Move to workspace dialog shows no key before its words arrive`, move && !(await keysShown(p)).length, { move, keys: await keysShown(p) })

      await click(p, '[data-testid=operator-console-open]')
      await sleep(1000)
      ok(`${code} 5 the operator console shows no key before its words arrive`, !(await keysShown(p)).length, await keysShown(p))

      await release()
      const pane = await shown(p, '[data-section=operator] [data-test=operator-heading]', 15000)
      await sleep(500)
      ok(`${code} 6 released: the operator console renders, with no key`, pane && !(await keysShown(p)).length, { pane, keys: await keysShown(p) })
      const plan = await shown(p, '[data-testid=channel-move-plan]', 15000)
      ok(`${code} 7 released: the Move to workspace dialog renders its plan, with no key`, plan && !(await keysShown(p)).length, { plan, keys: await keysShown(p) })
    } catch (e) {
      ok(`${code}: the steps ran to the end`, false, String(e.message).slice(0, 200))
    } finally {
      await ctx.close()
    }
  }
  /* p26-01: each opened while the catalogue is held stays shut, then renders once it is merged */
  const BOX = '[data-test=top-bar-omnibox] textarea'
  const PANEL = '[data-testid=search-panel]'
  const signIn = async (p, code) => {
    await p.goto(server.base + prefix(code) + '/lobby', { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    await p.evaluate(() => localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' })))
  }
  for (const code of split ? LOCALES : []) {
    console.log(`-- ${code}, p26-01, second catalogue held`)
    const { p, ctx, held, release } = await heldPage(browser)
    try {
      await signIn(p, code)
      await p.reload({ waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      const up = await shown(p, '[data-test=user-menu-trigger]', NAV_TIMEOUT)
      for (let i = 0; i < 40 && !held.length; i++) await sleep(250)
      ok(`${code} 8 the first screen is up and a chunk is held`, up && held.length > 0, { up, held: held.length })

      const made = await p.evaluate(async (name) => {
        const ch = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('channel')
        const row = ch ? await ch.createChannel(name) : null
        return String(row?.channel_id || '')
      }, `p26-01-${code}`)
      await click(p, '[data-testid=sidebar-tab-channels]')
      await shown(p, `[data-testid=sidebar-row-menu][data-menu-id="ch:${made}"]`)
      await click(p, `[data-testid=sidebar-row-menu][data-menu-id="ch:${made}"]`)
      const delItem = await shown(p, '[data-testid=sidebar-row-menu-delete]')
      await click(p, '[data-testid=sidebar-row-menu-delete]')
      await sleep(1000)
      ok(`${code} 9 Delete channel from a row menu shows no key before its words arrive`, Boolean(made) && delItem && !(await keysShown(p)).length, { made, delItem, keys: await keysShown(p) })

      await click(p, '[data-test=user-menu-trigger]')
      const actItem = await shown(p, '[data-test=user-menu-act-as]')
      await click(p, '[data-test=user-menu-act-as]')
      await sleep(1000)
      ok(`${code} 10 Act as from the avatar menu shows no key before its words arrive`, actItem && !(await keysShown(p)).length, { actItem, keys: await keysShown(p) })

      const box = await shown(p, BOX)
      await p.click(BOX)
      await p.type(BOX, '/s type:cal')
      await click(p, '[data-test=omnibox-search]')
      await sleep(1000)
      /* the search ran: the store opened the panel, which waits for its words */
      const ran = await p.evaluate(() => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('search')?.panelOpen))
      ok(`${code} 11 a search from the top bar shows no key before its words arrive`, box && ran && !(await keysShown(p)).length, { box, ran, keys: await keysShown(p) })

      await p.keyboard.down('Control')
      await p.keyboard.press('k')
      await p.keyboard.up('Control')
      await sleep(1000)
      ok(`${code} 12 the palette from its key shows no key before its words arrive`, !(await keysShown(p)).length, await keysShown(p))

      await release()
      const opened = {
        palette: await shown(p, '[data-testid=command-palette]', 15000),
        actAs: await shown(p, '[data-test=act-as-select]', 15000),
        del: await shown(p, '[data-testid=delete-channel-body]', 15000),
        panel: await shown(p, PANEL, 15000),
      }
      await sleep(500)
      ok(`${code} 13 released: the palette, Act as, the Delete confirm and the search panel render, with no key`, Object.values(opened).every(Boolean) && !(await keysShown(p)).length, { ...opened, keys: await keysShown(p) })
    } catch (e) {
      ok(`${code}: the p26-01 steps ran to the end`, false, String(e.message).slice(0, 200))
    } finally {
      await ctx.close()
    }
  }
  for (const code of split ? LOCALES : []) {
    console.log(`-- ${code}, p26-01, a cold /search?q= with the second catalogue held`)
    const { p, ctx, held, release } = await heldPage(browser)
    try {
      await signIn(p, code)
      const before = held.length
      await p.goto(server.base + prefix(code) + '/search?q=' + encodeURIComponent('type:cal'), { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      const left = await p.waitForFunction(() => !location.pathname.endsWith('/search'), { timeout: NAV_TIMEOUT }).then(() => true, () => false)
      const box = await shown(p, BOX, NAV_TIMEOUT)
      await sleep(1000)
      const panelShut = !(await p.$(PANEL))
      ok(`${code} 14 past the boot's bound the home page renders, with no panel and no key`, held.length > before && left && box && panelShut && !(await keysShown(p)).length, { held: held.length - before, left, box, panelShut, keys: await keysShown(p) })

      await release()
      const panel = await shown(p, `${PANEL} [data-testid=left-entry], ${PANEL} [data-test=side-search-empty]`, 15000)
      await sleep(500)
      ok(`${code} 15 released: the panel opens on its own with its results, with no key`, panel && !(await keysShown(p)).length, { panel, keys: await keysShown(p) })
    } catch (e) {
      ok(`${code}: the cold /search steps ran to the end`, false, String(e.message).slice(0, 200))
    } finally {
      await ctx.close()
    }
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `on-demand-words-wait: ${failed} FAILED` : `on-demand-words-wait: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
