// Stop a paused agent after N minutes (SPL-7187, spec 179 3.3.2 step 5): the
// workspace setting pause_stop_after_min in a REAL browser, against the mock
// bundle (the mock plays an admin; tenant-settings-mock.mjs keeps the key
// with the hub's range, 1..1440, default 17).
//
// Desktop:
//   1  Tenant settings -> General shows the block at the hub default, 17
//   2  set it to 25, save, leave the page and come back: 25
//   3  CONTROL: 0 is refused (below range: the stop is never off) and
//      nothing is saved; the hub's 400 bad_setting rule is
//      tests/unit/pause-stop-setting.test.mjs and
//      internal/hub/box_lane_paused_stop_test.go
// Phone, 360x780 dark L5 and 390x844 light L1:
//   4  no sideways scroll (document and every element: scrollLeft == 0)
//   5  every control 44..48 px tall
//
// Plant the defect and watch step 2 go red (the save is never clicked):
//   PROVE_RED=no-save node tests/e2e/pause-stop-setting.test.mjs
//
// Run:
//   BASE_URL=<generated mock bundle> pnpm run test:e2e pause-stop-setting
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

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

const BLOCK = '[data-test=tenant-pause-stop]'
const MINUTES = '[data-test=tenant-pause-stop-minutes]'
const SAVE = '[data-test=tenant-pause-stop-save]'
const value = (p, sel) => p.$eval(sel, (e) => e.value).catch(() => '')
const until = (p, fn, arg, ms) => p.waitForFunction(fn, { timeout: ms }, arg).then(() => true, () => false)

/** a fresh signed-in admin page */
async function open(browser, vp, { theme = 'dark', level = 3 } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
      localStorage.setItem('spool-theme', s.theme)
      localStorage.setItem('spool-font-size', String(s.level))
    } catch { /* about:blank */ }
  }, { theme, level })
  await setPageViewport(p, vp)
  await p.goto(server.base + '/tenant-settings/general', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
  return { p, ctx, errors }
}

/* away to Performance and back to General: the value is read again from the mock hub */
async function reopen(p) {
  await p.click('[data-test=tenant-settings-nav-performance]')
  await until(p, () => location.pathname.endsWith('/tenant-settings/performance'), null, 10000)
  await p.click('[data-test=tenant-settings-nav-general]')
  await p.waitForSelector(MINUTES, { visible: true, timeout: 10000 }).catch(() => null)
  await until(p, (s) => document.querySelector(s)?.value !== '', MINUTES, 5000)
}

async function typeInto(p, text) {
  await p.$eval(MINUTES, (e) => { e.value = ''; e.dispatchEvent(new Event('input', { bubbles: true })) })
  await p.type(MINUTES, text)
}

/* step 4: the document and every element under root */
const sideways = (p, root) => p.evaluate((r) => {
  const wide = []
  for (const el of document.querySelector(r)?.querySelectorAll('*') || []) {
    if (el.scrollLeft !== 0) wide.push(`scrollLeft ${el.tagName}.${el.className}`)
  }
  const d = document.documentElement
  return { doc: d.scrollWidth - d.clientWidth, docLeft: document.scrollingElement?.scrollLeft || 0, wide }
}, root)
const flat = (s) => s.doc <= 1 && s.docLeft === 0 && s.wide.length === 0

/* step 5: the visible controls' heights */
const heights = (p, sel) => p.$$eval(sel, (els) => els.filter((e) => e.offsetParent !== null)
  .map((e) => ({ id: e.getAttribute('data-test') || e.tagName, h: Math.round(e.getBoundingClientRect().height * 10) / 10 })))
const tapOk = (hs) => hs.length > 0 && hs.every((c) => c.h >= 44 && c.h <= 48)

const server = await startServer()
const browser = await launch()
try {
  /* ---- desktop ---- */
  const d = await open(browser, { width: 1280, height: 800 })
  const p = d.p
  const shown = await p.waitForSelector(`${BLOCK} ${MINUTES}`, { visible: true, timeout: NAV_TIMEOUT }).then(() => true, () => false)
  await until(p, (s) => document.querySelector(s)?.value !== '', MINUTES, 5000)
  const first = await value(p, MINUTES)
  ok('1 General shows the pause stop block at the hub default, 17', shown && first === '17', { shown, first })

  await typeInto(p, '25')
  if (RED !== 'no-save') await p.click(SAVE)
  const notice = await until(p, (s) => Boolean(document.querySelector(s)), '[data-test=tenant-pause-stop-notice]', 5000)
  await reopen(p)
  const back = await value(p, MINUTES)
  ok('2 25 is saved and reads back as 25', notice && back === '25', { notice, back })

  await typeInto(p, '0')
  const disabled = await p.$eval(SAVE, (e) => e.disabled).catch(() => false)
  const under = await p.$eval(MINUTES, (e) => e.validity.rangeUnderflow).catch(() => false)
  await p.click(SAVE).catch(() => {})
  await reopen(p)
  const kept = await value(p, MINUTES)
  ok('3 CONTROL: 0 is refused (below range) and nothing is saved', disabled && under && kept === '25', { disabled, under, kept })
  ok('desktop: no unexpected page errors', d.errors.length === 0, d.errors)
  await d.ctx.close()

  /* ---- phone ---- */
  for (const [vp, theme, level] of [[{ width: 360, height: 780 }, 'dark', 5], [{ width: 390, height: 844 }, 'light', 1]]) {
    const tag = `${vp.width}x${vp.height} ${theme} L${level}`
    const g = await open(browser, { ...vp, isMobile: true, hasTouch: true }, { theme, level })
    const on = await g.p.waitForSelector(`${BLOCK} ${SAVE}`, { timeout: NAV_TIMEOUT }).then(() => true, () => false)
    await g.p.$eval(BLOCK, (e) => e.scrollIntoView({ block: 'start' })).catch(() => {})
    await until(g.p, (s) => document.querySelector(s)?.value !== '', MINUTES, 5000)
    const sx = await sideways(g.p, '[data-test=tenant-settings]')
    ok(`4 ${tag}: no sideways scroll`, on && flat(sx), sx)
    const hs = await heights(g.p, `${BLOCK} input, ${BLOCK} button`)
    ok(`5 ${tag}: controls 44..48 px`, tapOk(hs), hs)
    ok(`${tag}: no unexpected page errors`, g.errors.length === 0, g.errors)
    await g.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\npause-stop-setting: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
