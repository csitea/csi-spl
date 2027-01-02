// SPL-10440 (DT-11): an Issues list with no row says which is true, no issue yet
// or no match. In a REAL browser on the generated mock bundle, at 1440 and 390 px;
// the mock tenant starts with one epic and no issue, so its list is empty.
// Run: BASE_URL=<generated mock bundle> pnpm run test:e2e issues-none-yet (SHOT_DIR=<dir> saves screenshots)
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOT_DIR = process.env.SHOT_DIR || ''
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : createRequire(import.meta.url).resolve(spec)).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

async function open(browser, vp, path, stored = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((kv) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
      for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, v)
    } catch { /* about:blank */ }
    /* 9: every empty text drawn, from the first paint on */
    window.__empties = []
    new MutationObserver(() => {
      for (const s of ['issues-none', 'issues-empty']) if (document.querySelector(`[data-test=${s}]`)) window.__empties.push(s)
    }).observe(document, { childList: true, subtree: true })
  }, stored)
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  return { p, ctx, errors }
}

/* what the empty list shows; an element with no box is not shown */
const look = (p) => p.evaluate(() => {
  const el = (s) => [...document.querySelectorAll(`[data-test=${s}]`)].find((e) => e.getClientRects().length)
  return { none: el('issues-none')?.querySelector('p')?.textContent.trim() || '', add: el('issues-none-new')?.textContent.trim() || '',
    empty: el('issues-empty')?.textContent.trim() || '', clear: Boolean(el('issues-filter-clear')), wide: document.documentElement.scrollWidth > window.innerWidth }
})
async function shows(p, want) {
  const hit = (got) => Object.entries(want).every(([k, v]) => got[k] === v)
  let got = await look(p)
  for (const end = Date.now() + 10000; !hit(got) && Date.now() < end; got = await look(p)) await new Promise((r) => setTimeout(r, 100))
  return { pass: hit(got), got }
}
const NONE = { none: 'No issues yet.', add: 'New issue', empty: '', clear: false, wide: false }
const NO_MATCH = { none: '', add: '', empty: 'No issues match.', clear: true }

async function width(browser, vp) {
  const w = vp.width
  const phone = Boolean(vp.isMobile)
  const check = async (name, p, want) => { const r = await shows(p, want); ok(`${w}: ${name}`, r.pass, r.got) }
  const shot = (p, name) => (SHOT_DIR ? p.screenshot({ path: `${SHOT_DIR}/${name}-${w}.png` }) : null)
  const sheet = (p) => (phone ? p.click('[data-test=issues-filters-open]') : null)

  const a = await open(browser, vp, '/issues')
  const p = a.p
  await check('1 no issue, no filter: No issues yet and New issue, no Clear filters', p, NONE)
  await shot(p, 'none-yet')
  await sheet(p)
  if (phone) await check('1b the filter sheet has no Clear filters either', p, { none: NONE.none, clear: false })
  await p.waitForSelector('[data-test=issues-filter-level]', { visible: true, timeout: 8000 })
  await p.select('[data-test=issues-filter-level]', '3')
  await check('3 a filter with no match: No issues match and Clear filters', p, NO_MATCH)
  await shot(p, 'no-match')
  await p.click('[data-test=issues-filter-clear]')
  if (phone) await p.click('[data-test=issues-filter-sheet-done]')
  await check('4 Clear filters brings No issues yet back', p, NONE)
  const add = await p.$('[data-test=issues-none-new]')
  if (add) await add.click()
  const draft = await p.waitForSelector(phone ? '[data-test=issues-detail]' : '[data-test=issues-newrow]', { visible: true, timeout: 8000 }).then(() => true, () => false)
  const again = await p.$('[data-test=issues-none-new]')
  ok(`${w}: 2 New issue opens the draft, offered once`, Boolean(add) && draft && !again, { add: Boolean(add), draft, again: Boolean(again) })
  ok(`${w}: no page errors`, a.errors.length === 0, a.errors)
  await a.ctx.close()

  const e = await open(browser, vp, '/issues?epic=SPL-1')
  await sheet(e.p)
  await check('5 an epic with no issue is a narrowed list', e.p, NO_MATCH)
  await e.ctx.close()

  const r = await open(browser, vp, '/issues', { 'spool.mock.me': JSON.stringify({ role: 'demo_user', permissions: ['topics.read'] }) })
  await check('6 who may not write sees no button', r.p, { ...NONE, add: '' })
  await r.ctx.close()

  if (!phone) {
    const v = await open(browser, vp, '/issues?view=status')
    await check('7 By status says the same', v.p, NONE)
    await v.ctx.close()
  }

  const c = await open(browser, vp, '/issues', { 'spool.mock.issues-seed': '2' })
  const rows = await c.p.waitForSelector(phone ? '[data-test=issues-card]' : '[data-test=issues-row]', { visible: true, timeout: NAV_TIMEOUT }).then(() => true, () => false)
  await check('8 CONTROL: with issues, neither text', c.p, { none: '', add: '', empty: '' })
  const drawn = await c.p.evaluate(() => window.__empties)
  ok(`${w}: 9 neither text was drawn before the rows`, rows && drawn.length === 0, { rows, drawn: drawn.length })
  await c.ctx.close()
}

const server = await startServer()
const browser = await launch()
try {
  await width(browser, { width: 1440, height: 900 })
  await width(browser, { width: 390, height: 844, isMobile: true, hasTouch: true })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissues-none-yet: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
