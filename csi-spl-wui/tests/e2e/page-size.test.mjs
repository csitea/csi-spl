// SPL-6933 (owner, t1 07de163f msg 31c9bdc6): "a default setting for page
// size in the personal settings ... the default should be 30 ... , but
// options should be any number between 1 and 999". In a REAL browser, against
// the mock bundle (PUT /preferences answered as the hub would, bodies kept):
//
//   1  Settings -> Behaviour shows "Page size" at the default 30
//   2  setting 5 saves page_size 5 and the field reads 5
//   3  CONTROL: 0 is refused in the page (a status line, the field back to
//      5) and nothing is sent; the hub's own 400 is TestPageSizePreferenceDoor
//   4  Issues (12 seeded mock issues) then lists 5 rows, and one Load more
//      makes it 10
//   5  no page errors
//
// Plant the defect and watch step 4 go red (5 is never saved, the list keeps
// the default 30):
//   PROVE_RED=no-save node tests/e2e/page-size.test.mjs
//
// A loaded runner, made reproducible (SPL-9653): the save answered late keeps
// the field disabled, and a test that typed into it then lost step 3 red:
//   SLOW_SAVE_MS=1500 node tests/e2e/page-size.test.mjs
//
// Run:
//   BASE_URL=<generated mock bundle> pnpm run test:e2e page-size
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''
/* the hub's answer to PUT /preferences held back this long: a loaded runner, made reproducible */
const SLOW_SAVE_MS = Number(process.env.SLOW_SAVE_MS ?? 0)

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

const FIELD = '[data-test=page-size-input]'
const ROWS = '[data-test=issues-row]'
const until = (p, fn, arg, ms) => p.waitForFunction(fn, { timeout: ms }, arg).then(() => true, () => false)
const rowCount = (p) => p.$$eval(ROWS, (els) => els.length).catch(() => -1)

/** a fresh signed-in page; PUT /preferences answered as the hub would, bodies kept in `saved` */
async function open(browser, path) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  const saved = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    if (r.isInterceptResolutionHandled()) return
    if (r.method() === 'PUT' && /\/preferences$/.test(new URL(r.url()).pathname)) {
      saved.push(r.postData() || '')
      const answer = () => r.respond({ status: 200, contentType: 'application/json', body: r.postData() || '{}' })
      return SLOW_SAVE_MS > 0 ? setTimeout(answer, SLOW_SAVE_MS) : answer()
    }
    return r.continue()
  })
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
      localStorage.setItem('spool.mock.issues-seed', '12') // 12 mock issues: a page of 5, then 10
    } catch { /* about:blank */ }
  })
  const vp = { width: 1280, height: 900 }
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
  return { p, ctx, errors, saved }
}

/** the field's text replaced by `text`, then committed (change fires on Tab).
 *  The field is disabled while a save is in flight and drops every key typed
 *  into it then (the step 3 red of run 51949566925): wait until it takes input. */
async function enter(p, text) {
  if (!(await until(p, (s) => document.querySelector(s)?.disabled === false, FIELD, NAV_TIMEOUT))) return
  /* a number input takes no text selection: empty it, then type */
  await p.$eval(FIELD, (e) => { e.value = '' })
  await p.type(FIELD, text)
  await p.keyboard.press('Tab')
}

const server = await startServer()
const browser = await launch()
try {
  const d = await open(browser, '/lobby?settings=behaviour')
  const p = d.p
  const shown = await p.waitForSelector(FIELD, { visible: true, timeout: NAV_TIMEOUT }).then(() => true, () => false)
  const first = await p.$eval(FIELD, (e) => e.value).catch(() => '')
  ok('1 Settings -> Behaviour shows "Page size" at the default 30', shown && first === '30', { shown, first })

  if (RED !== 'no-save') await enter(p, '5')
  /* the save has ended when the field is enabled again (it is disabled while saving) */
  const five = await until(p, (s) => { const e = document.querySelector(s); return e?.value === '5' && !e.disabled }, FIELD, 5000 + SLOW_SAVE_MS)
  ok('2 setting 5 saves page_size 5 and the field reads 5', five && d.saved.some((b) => /"page_size":5\b/.test(b)), d.saved)

  const before = d.saved.length
  await enter(p, '0')
  const said = await until(p, () => Boolean(document.querySelector('[data-test=page-size-status]')?.textContent.trim()), null, 5000)
  const back = await p.$eval(FIELD, (e) => e.value).catch(() => '')
  ok('3 CONTROL: 0 is refused in the page, the field goes back, nothing is sent', said && back === (RED === 'no-save' ? '30' : '5') && d.saved.length === before, { said, back, sent: d.saved.slice(before) })

  /* the list: Issues, reached in the app so the claim stays as the save left it */
  await p.keyboard.press('Escape')
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/issues'))
  await p.waitForSelector(ROWS, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  await until(p, (s) => document.querySelectorAll(s).length > 0, ROWS, 10000)
  const page1 = await rowCount(p)
  const more = await p.$('[data-test=issues-load-more]')
  if (more) await more.click()
  await until(p, (s) => document.querySelectorAll(s).length >= 10, ROWS, 10000)
  const page2 = await rowCount(p)
  ok('4 Issues lists 5 rows, and one Load more makes it 10', page1 === 5 && Boolean(more) && page2 === 10, { page1, more: Boolean(more), page2 })
  ok('5 no page errors', d.errors.length === 0, d.errors)
  await d.ctx.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\npage-size: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
