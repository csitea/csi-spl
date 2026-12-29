// SPL-9682 (owner HUM-10, t1 96cccb6b): after a deploy a phone showed the new
// page with the previous build's main stylesheet on top.
//
// A lazy chunk imports the entry as "#entry" (the import map), so its file
// name does not change when only the entry does, but its preload list names
// the entry's stylesheet by hash. /_nuxt/** is immutable: the browser keeps
// the old chunk, and its list put the old entry.<hash>.css behind the new one.
//
// Real browser, HTTP cache and service worker on, 390 px, mock tenant. A
// server in front of the bundle plays the deploys: an earlier build is the
// same bundle with other entry file names and a stylesheet that lets the open
// discussion's title have 3 lines.
//
//   S  a discussion read on the old build, a deploy, a reload: the kept chunks
//      still name the old stylesheet; the page has one and a 2-line title
//   D  the same over two deploys
//   T  a tab opened before the deploy, never reloaded, opens the discussion
//      after it: one stylesheet, its own, and no reload (a draft is never at risk)
//
//   BASE_URL=<generated mock bundle> [OUT=<dir>] node tests/e2e/one-entry-stylesheet.test.mjs
//   PREV_BASE_URL=<the previous real bundle> BASE_URL=... : case S on two real builds
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const BASE = (process.env.BASE_URL || '').replace(/\/+$/, '')
const PREV = (process.env.PREV_BASE_URL || '').replace(/\/+$/, '')
if (!BASE) {
  console.error('one-entry-stylesheet: set BASE_URL to a generated bundle (nuxi dev has no hashed chunks)')
  process.exit(1)
}
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })
const LONG = 'c7c7c7c7-c7c7-4c7c-8c7c-c7c7c7c7c7c7'
const TITLE = 'Comprehensive mobile workspace arrangement: moving priority dropdowns, compacting pause controls and keeping headers under one quarter of the phone viewport height'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const HEADING = '[data-test=topic-section] [data-test=topic-heading]'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

const shell = await (await fetch(`${BASE}/200.html`)).text()
const CSS = /<link rel="stylesheet" href="\/_nuxt\/(entry\.[\w-]+\.css)"/.exec(shell)?.[1]
const JS = /"#entry":"\/_nuxt\/([\w-]+\.js)"/.exec(shell)?.[1]
/* SPL-9967: a chunk names the stylesheet by its import map key */
const KEY = /"\/_nuxt\/([\w-]+\.css)":"\/_nuxt\/entry\./.exec(shell)?.[1] || CSS
if (!CSS || !JS) throw new Error(`200.html names no entry stylesheet or no #entry: ${CSS} ${JS}`)

/** A front for the bundle; `site.age` is how many deploys old the served build is. */
async function startSite() {
  const site = { age: 0, asked: [] }
  const cssName = (n) => (n ? `entry.Earlier${n}.css` : CSS)
  const jsName = (n) => (n ? `Earlier${n}.js` : JS)
  const server = createServer(async (req, res) => {
    const { age } = site
    const path = req.url.split('?')[0]
    const file = path.slice(path.lastIndexOf('/') + 1)
    const nuxt = path.startsWith('/_nuxt/')
    if (nuxt) site.asked.push({ age, file })
    const real = PREV && age
    let from = req.url
    if (!real && age && file === cssName(age)) from = `/_nuxt/${CSS}`
    if (!real && age && file === jsName(age)) from = `/_nuxt/${JS}`
    try {
      const up = await fetch(`${real ? PREV : BASE}${from}`)
      const type = up.headers.get('content-type') || 'application/octet-stream'
      let body = Buffer.from(await up.arrayBuffer())
      if (!real && age && /html|javascript|css/.test(type)) {
        let text = body.toString('utf8').replaceAll(CSS, cssName(age)).replaceAll(JS, jsName(age))
        if (file === cssName(age)) text += '\n[data-test=topic-heading]{-webkit-line-clamp:3!important}'
        body = Buffer.from(text)
      }
      /* firebase.json: hashed files are immutable, all else is revalidated */
      const keep = nuxt && up.status === 200 && !path.startsWith('/_nuxt/builds/')
      res.writeHead(up.status, { 'content-type': type, 'cache-control': keep ? 'public, max-age=31536000, immutable' : 'public, max-age=0, must-revalidate' })
      res.end(body)
    } catch (e) {
      res.writeHead(502).end(String(e))
    }
  })
  await new Promise((r) => server.listen(0, '127.0.0.1', r))
  site.base = `http://127.0.0.1:${server.address().port}`
  site.stop = () => { server.closeAllConnections(); server.close() }
  return site
}

async function launch() {
  const require = createRequire(import.meta.url)
  const mod = await import(pathToFileURL(require.resolve('puppeteer-core')).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

async function open(browser, site) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  const row = { msg_id: 'd7d7d7d7-d7d7-4d7d-8d7d-d7d7d7d7d7d7', task_id: LONG, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: TITLE, channel: 'lobby', is_parent: 1 }
  await p.evaluateOnNewDocument((claims, extra) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.extra-messages', extra)
    } catch { /* about:blank */ }
  }, CLAIMS, JSON.stringify([row]))
  await p.goto(`${site.base}/`, { waitUntil: 'load' })
  await settled(p)
  p.done = () => ctx.close()
  return p
}
/** The shell is up and the service worker controls the page. */
async function settled(p) {
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: 60000 })
  await p.waitForFunction(() => navigator.serviceWorker.controller !== null, { timeout: 30000 })
}
async function read(p) {
  await p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to).then(() => {}), `/lobby?topic=${LONG}`)
  await p.waitForFunction((h) => document.querySelector(h)?.textContent.includes('Comprehensive'), { timeout: 30000 }, HEADING)
  await p.waitForSelector('[data-test=topic-section] [data-testid=card-clip-control]', { timeout: 30000 })
  await p.waitForNetworkIdle({ idleTime: 1000, timeout: 30000 })
  return p.$eval(HEADING, (e) => {
    const cs = getComputedStyle(e)
    return {
      lines: Math.round((e.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom)) / parseFloat(cs.lineHeight)),
      sheets: [...document.querySelectorAll('link[rel=stylesheet]')].map((l) => l.href.split('/').pop()).filter((f) => /^entry\./.test(f)),
    }
  })
}
const shot = (p, name) => (OUT ? p.screenshot({ path: `${OUT}/${name}.png` }) : null)

/** Read a discussion `deploys` builds ago, then after each deploy reload and read it. */
async function readAcross(browser, tag, deploys) {
  const site = await startSite()
  site.age = deploys
  const p = await open(browser, site)
  await read(p)
  await shot(p, `${tag}-before`)
  const first = new Set(site.asked.map((a) => a.file))
  for (site.age = deploys - 1; site.age >= 0; site.age--) {
    await p.reload({ waitUntil: 'load' })
    await settled(p)
    if (site.age) { await read(p); continue }
    const s = await read(p)
    await shot(p, `${tag}-after`)
    const html = await (await fetch(`${site.base}/200.html`)).text()
    ok(`${tag}: the page has one main stylesheet, the new build's`, s.sheets.length === 1 && html.includes(s.sheets[0]), s)
    ok(`${tag}: the title is 2 lines`, s.lines === 2, s)
    const again = site.asked.filter((a) => a.age === 0 && a.file !== JS && a.file !== CSS && first.has(a.file))
    ok(`${tag}: control: the lazy chunks of the first build came from the browser's cache`, first.size > 20 && again.length === 0, { first: first.size, again: again.slice(0, 5) })
    break
  }
  await p.done()
  site.stop()
}

async function openTab(browser) {
  const site = await startSite()
  site.age = 1
  const p = await open(browser, site)
  await p.waitForNetworkIdle({ idleTime: 1000, timeout: 30000 })
  await p.evaluate(() => { window.__mark = 1 })
  site.age = 0
  const s = await read(p)
  await shot(p, 'T-after')
  ok('T: the open tab keeps one main stylesheet, its own', s.sheets.length === 1 && s.sheets[0] === 'entry.Earlier1.css', s)
  ok('T: no reload', await p.evaluate(() => window.__mark === 1))
  const lists = await p.evaluate(async (files, key) => {
    const texts = await Promise.all(files.map((f) => fetch(`/_nuxt/${f}`).then((r) => r.text())))
    return texts.filter((t) => t.includes(key)).length
  }, site.asked.filter((a) => a.age === 0 && a.file.endsWith('.js')).map((a) => a.file), KEY)
  ok('T: control: a chunk of the new build that the tab loaded names a main stylesheet', lists > 0, lists)
  await p.done()
  site.stop()
}

const browser = await launch()
try {
  /* each case has its own browser context and server: they run side by side */
  const cases = [readAcross(browser, 'S', 1), ...(PREV ? [] : [readAcross(browser, 'D', 2), openTab(browser)])]
  for (const c of await Promise.allSettled(cases)) if (c.status === 'rejected') throw c.reason
} catch (e) {
  ok('the run ends without an error', false, String(e?.stack || e))
} finally {
  await browser.close()
}
const failed = results.filter((r) => !r.ok)
console.log(`\none-entry-stylesheet: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
