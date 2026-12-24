// SPL-9283 (owner, t1 3d25fd24 msg df26413c: "all of the links you have sent
// do not work"): a cold load of /issues/<KEY>, signed in, in a real browser on
// the mock bundle, at 1440 and 390.
//
//   1  /issues/SPL-2 opens the issue, the address is the owner's format
//   2  /fi/issues/SPL-2: the same, the locale kept
//   3  an unknown key and a malformed one: the issues page with its list, no
//      issue open, no error page
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e issue-path
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const VIEWPORTS = [
  { tag: '1440', vp: { width: 1440, height: 900 }, row: '[data-test=issues-row]' },
  { tag: '390', vp: { width: 390, height: 844, isMobile: true, hasTouch: true }, row: '[data-test=issues-card]' },
]
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

async function open(browser, vp, path) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  /* issues-shaped: the mock tenant holds SPL-1..8 (tests/e2e/issues-list-url.test.mjs) */
  await p.evaluateOnNewDocument((s) => {
    try { localStorage.setItem('spool.mock.session', s); localStorage.setItem('spool.mock.issues-shaped', '1') } catch { /* about:blank */ }
  }, SESSION)
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  return { p, ctx, errors }
}

const shows = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: 15000 }).then(() => true, () => false)
const at = (p) => { const u = new URL(p.url()); return { path: u.pathname, ...Object.fromEntries(u.searchParams) } }

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp, row } of VIEWPORTS) {
    for (const [n, path, want] of [['1', '/issues/SPL-2', '/issues'], ['2', '/fi/issues/SPL-2', '/fi/issues']]) {
      const { p, ctx, errors } = await open(browser, vp, path)
      const opened = await shows(p, '[data-test=issues-detail]')
      /* the key: in the dialog's title above 820 px, in the detail's own header on a phone */
      const text = opened ? await p.$eval('[data-test=issues-detail]', (e) => (e.closest('[role=dialog]') || e).textContent) : ''
      const q = at(p)
      ok(`${n} ${tag}: ${path} opens SPL-2 at the owner's address`, opened && text.includes('SPL-2') && errors.length === 0 &&
        q.path === want && q.view === 'list' && q.fold === 'wip,blocked,qas' && q.issue === 'SPL-2', { opened, q, errors })
      await ctx.close()
    }
    for (const key of ['SPL-99999', 'no-such-key']) {
      const { p, ctx, errors } = await open(browser, vp, `/issues/${key}`)
      const list = await shows(p, row)
      const modal = await p.$('[data-test=issues-detail]')
      ok(`3 ${tag}: /issues/${key} ends on the issues list, nothing open`, list && !modal && at(p).path === '/issues' && errors.length === 0, { list, modal: Boolean(modal), q: at(p), errors })
      await ctx.close()
    }
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissue-path: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
