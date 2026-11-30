// SPL-6905 (owner HUM-10, t1 c0593572, msgs 60459fa2 and af77e50f): the
// composer's "No file attached" notice "cannot close ... without actually
// refreshing the page"; "it should be possible to close it from a small x on
// the left or right of the error msg based on the either windows or mac
// settings for the current user".
//
// In a real browser on the mock tenant, 1440 px, once per close_buttons value:
//   N1  cancelling the file dialog shows the notice, with exactly ONE close X
//   N2  the X sits at the notice's left edge with Mac (the default) and at its
//       right edge with Windows
//   N3  a click on the X removes the notice, and the page did not reload
//   N4  (Mac) Esc on the focused X closes a second notice too
//   CONTROL: on the build before this change the notice has no X, so N1..N4
//   fail.
//
// Run:
//   node tests/e2e/composer-notice-close.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/composer-notice-close.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const FORM = 'form.omnibox--global'
const ATTACH = `${FORM} [data-testid=attach]`
const NOTICE = `${FORM} [data-testid=attach-nothing]`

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
        headless: true, defaultViewport: { width: 1440, height: 900 }, args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* the lobby, signed in as the mock member with this close_buttons value */
async function openLobby(p, base, mode) {
  await p.goto(base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate((mode) => localStorage.setItem('spool.mock.session', JSON.stringify({
    hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', close_buttons: mode,
  })), mode)
  await p.goto(base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(ATTACH, { visible: true, timeout: NAV_TIMEOUT })
  await p.evaluate(() => { document.getElementById('nuxt-devtools-container')?.remove(); window.__noReload = 1 })
}

/* the file dialog opens and is cancelled: the notice comes up */
async function cancelPick(p) {
  const [chooser] = await Promise.all([
    p.waitForFileChooser({ timeout: 5000 }).catch(() => null),
    p.click(ATTACH),
  ])
  if (chooser) await chooser.cancel()
  return p.waitForSelector(NOTICE, { visible: true, timeout: 8000 }).then(() => true).catch(() => false)
}

/* the notice's X: how many, which side, and its gap to each notice edge */
const xGeometry = (p) => p.evaluate((NOTICE) => {
  const n = document.querySelector(NOTICE)
  const xs = n ? [...n.querySelectorAll('[data-testid=notice-close]')] : []
  if (xs.length !== 1) return { count: xs.length }
  const a = n.getBoundingClientRect()
  const x = xs[0].getBoundingClientRect()
  return {
    count: 1, side: xs[0].getAttribute('data-close-side'), label: xs[0].getAttribute('aria-label'),
    left: Math.round(x.left - a.left), right: Math.round(a.right - x.right), w: Math.round(x.width),
  }
}, NOTICE)

const gone = (p) => p.waitForFunction((NOTICE) => !document.querySelector(NOTICE), { timeout: 5000 }, NOTICE)
  .then(() => true).catch(() => false)

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))

  for (const [tag, mode, want] of [['M', 'mac', 'start'], ['W', 'windows', 'end']]) {
    await openLobby(p, server.base, mode)
    const shown = await cancelPick(p)
    const g = await xGeometry(p)
    ok(`${tag}1 ${mode}: the notice shows with one close X`, shown && g.count === 1 && !!g.label, { shown, ...g })
    const placed = want === 'start' ? g.left < 16 && g.right > 100 : g.right < 16 && g.left > 100
    ok(`${tag}2 ${mode}: the X is on the ${want === 'start' ? 'left' : 'right'}`, g.count === 1 && g.side === want && placed, g)
    await p.click(`${NOTICE} [data-testid=notice-close]`).catch(() => {})
    const closed = await gone(p)
    const kept = await p.evaluate(() => window.__noReload === 1)
    ok(`${tag}3 ${mode}: the X closes it, no reload`, closed && kept, { closed, kept })
    if (mode === 'mac') {
      const again = await cancelPick(p)
      await p.focus(`${NOTICE} [data-testid=notice-close]`).catch(() => {})
      await p.keyboard.press('Escape')
      ok(`${tag}4 ${mode}: Esc on the focused X closes it`, again && await gone(p), { again })
    }
  }

  ok('5 no page errors', errors.length === 0, errors.slice(0, 3))
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`composer-notice-close: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
