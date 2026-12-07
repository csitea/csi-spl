// SPL-7434 (owner HUM-10, t1 cc717229, msg c10c76e3): on a phone, Back
// used to move the top section strip (the row of section icons): "The
// roller should stay where it is." A history step (Back, Forward) keeps the
// strip's scroll where the reader left it, even when the section it lands
// on is off screen; a tap or a link still brings that section's control in.
//
// At 360, 390 and 412 px, from Issues: scroll the strip until the Issues
// control is out of view, tap a section page in view, press Back: the strip's scrollLeft is the one before Back (within
// 2 px), and again after Forward. Red control: without the change Back
// re-centres the strip on the control of the section it lands on.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/section-strip-back-keeps-scroll.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* the strip's scrollLeft once it has held still for two polls in a row */
async function settled(p, max = 6000) {
  const end = Date.now() + max
  let prev = null
  while (Date.now() < end) {
    const s = await p.evaluate(() => {
      const strip = document.querySelector('[data-testid=sidebar-rail]')
      return { left: strip ? Math.round(strip.scrollLeft) : null, path: location.pathname }
    })
    if (prev && prev.left === s.left && prev.path === s.path) return s
    prev = s
    await sleep(250)
  }
  return prev
}

/* sections whose control opens a page (a history entry), not a list in place */
const PAGES = ['calendar', 'notes', 'monitoring', 'reporting', 'archive']

/* the first page section fully in view, and whether the selected control is
   out of view (what made Back move the strip) */
const pick = (p) => p.evaluate((pages) => {
  const strip = document.querySelector('[data-testid=sidebar-rail]')
  const b = strip.getBoundingClientRect()
  const inView = (e) => { const r = e.getBoundingClientRect(); return r.left >= b.left - 1 && r.right <= b.right + 1 }
  const real = [...strip.querySelectorAll('.sidebar-rail__tabs > .sidebar-tab')]
  const sel = real.find((e) => e.getAttribute('aria-selected') === 'true')
  const next = real.find((e) => e !== sel && inView(e) && pages.some((id) => e.getAttribute('data-testid') === 'sidebar-tab-' + id))
  return { id: next?.getAttribute('data-testid') || '', selOut: sel ? !inView(sel) : null }
}, PAGES)

/* scroll the strip by whole controls until the selected one is out of view */
const scrollAway = (p) => p.evaluate(async () => {
  const strip = document.querySelector('[data-testid=sidebar-rail]')
  const step = strip.querySelector('.sidebar-rail__tabs > .sidebar-tab').getBoundingClientRect().width
  strip.scrollLeft += step * 4
  strip.dispatchEvent(new Event('scroll'))
  await new Promise((r) => setTimeout(r, 400))
})

const srv = await startServer()
const browser = await launch()
try {
  for (const width of [360, 390, 412]) {
    const p = await browser.newPage()
    p.setDefaultNavigationTimeout(NAV_TIMEOUT)
    await p.evaluateOnNewDocument(() => localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })))
    await p.setViewport({ width, height: 844, isMobile: true, hasTouch: true })
    await p.goto(`${srv.base}/issues`, { waitUntil: 'networkidle2' })
    await p.waitForSelector('[data-testid=sidebar-rail]', { visible: true })
    await settled(p)
    await scrollAway(p)
    const start = await settled(p)
    const target = await pick(p)
    ok(`${width}px: the strip is scrolled off its selected control and a section is in view`, Boolean(target.id) && target.selOut === true, { start, target })
    if (!target.id) { await p.close(); continue }
    await p.click(`[data-testid=${target.id}]`)
    const there = await settled(p)
    await p.goBack()
    const back = await settled(p)
    ok(`${width}px: Back keeps the strip where it was (within 2 px)`, there.path !== start.path && back.path === start.path && Math.abs(back.left - there.left) <= 2, { there, back })
    await p.goForward()
    const fwd = await settled(p)
    ok(`${width}px: Forward keeps it too`, fwd.path === there.path && Math.abs(fwd.left - back.left) <= 2, { back, fwd })
    await p.close()
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nsection-strip-back-keeps-scroll: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  for (const f of failed) console.log(`  FAILED: ${f.name}`)
  process.exit(1)
}
