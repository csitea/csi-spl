// SPL-6821 (owner HUM-10, t1 e4fea77d, msgs cc172502, b36cabb9, cdd8c4da):
// every left rail section remembers its own left pane width, in this session,
// after a reload, after a sign-out + sign-in and in another browser.
//
//   mock tenant, signed in as HUM-1, 1440x900. The hub's PUT /preferences is
//   played in this test (request interception): the pane_sizes it receives is
//   what GET /session hands the next sign-in (claims.pane_sizes).
//     W1 Channels set to 244 px (the shell divider, keys)
//     W2 Flow (a rail tab, no route change) starts from the old shared width
//        and is set to 340 px; Channels is 244 again on its tab
//     W3 Calendar's months strip (its own divider) set to 404 px
//     W4 back and forth: Channels 244, Calendar 404, Flow 340
//     W5 on Calendar the shell's sidebar divider is gone (it moved nothing)
//     R1 reload on /calendar: 404; Channels 244; Flow 340
//     A1 the account holds one set per section (channel, flow, calendar)
//     O1 sign out, sign in on the same browser: each width again
//     B1 another browser (an empty profile, the account only): each width
//     X1 sign out, sign in as another member with no saved set: the defaults,
//        and its first drag PUTs no width of the member before (R7 W1)
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e pane-width-per-section
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const HUM = 'HUM-1'
const PATH = '/channel/feedback'
const SHELL_BAR = '.spool-shell > [data-testid=pane-divider-sidebar]'
const CAL_BAR = '[data-test=calendar-page] [data-testid=pane-divider-sidebar]'
/* the account write is debounced 500 ms after the last key */
const SAVE_WAIT = 900
const W = { channel: 244, flow: 340, calendar: 404 }
/* SIDEBAR_DEFAULT in utils/pane-widths.mjs */
const DEFAULT = 260

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const near = (a, b) => typeof a === 'number' && Math.abs(a - b) <= 1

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
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* the hub's preferences store, played here: the last pane_sizes PUT */
const account = { pane_sizes: null, puts: 0 }

async function open(ctx, base, errors) {
  const p = await ctx.newPage()
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    if (req.method() === 'PUT' && /\/preferences(\?|$)/.test(req.url())) {
      try {
        const body = JSON.parse(req.postData() || '{}')
        if ('pane_sizes' in body) { account.pane_sizes = body.pane_sizes; account.puts++ }
      } catch { /* not ours */ }
      return req.respond({ status: 200, contentType: 'application/json', body: '{"ok":true}' })
    }
    return req.continue()
  })
  await p.setViewport({ width: 1440, height: 900 })
  await p.goto(base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  return p
}

/* sign in as the mock member; the claims carry what GET /session would */
async function signIn(p, base, paneSizes, hum = HUM) {
  await p.evaluate((hum, sizes) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum, name: 'Admin', email: 'admin@example.com', t: 'mock', pane_sizes: sizes }))
  }, hum, paneSizes)
  await p.goto(base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(SHELL_BAR, { timeout: NAV_TIMEOUT })
  await sleep(600)
}

async function rail(p, id) {
  await p.click(`[data-testid=sidebar-tab-${id}]`)
  if (id === 'calendar') await p.waitForSelector(CAL_BAR, { timeout: NAV_TIMEOUT })
  else await p.waitForSelector(SHELL_BAR, { timeout: NAV_TIMEOUT })
  await sleep(500)
}

/* the left width the reader sees in the open section */
const leftWidth = (p) => p.evaluate(() => {
  const strip = document.querySelector('.calendar-body__strip')
  const el = strip || document.querySelector('nav.sidebar')
  return el ? Math.round(el.getBoundingClientRect().width) : null
})

/* Home, then 16 px steps right: a width the keys reach exactly */
async function setWidth(p, bar, px) {
  await p.focus(bar)
  await p.keyboard.press('Home')
  for (let i = 0; i < (px - 180) / 16; i++) await p.keyboard.press('ArrowRight')
  await sleep(SAVE_WAIT)
}

const server = await startServer()
const browser = await launch()
try {
  const errors = []
  const p = await open(browser, server.base, errors)
  await signIn(p, server.base, null)
  /* an old shared set from before SPL-6821: Flow and Calendar start from it */
  await p.evaluate(() => localStorage.setItem('spool.pane-widths', JSON.stringify({ views: { default: { sidebar: 276 } } })))
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(SHELL_BAR, { timeout: NAV_TIMEOUT })
  await sleep(600)

  await setWidth(p, SHELL_BAR, W.channel)
  ok('W1 Channels set', near(await leftWidth(p), W.channel), { w: await leftWidth(p) })

  await rail(p, 'flow')
  const flowPath = await p.evaluate(() => location.pathname)
  const flowStart = await leftWidth(p)
  ok('W2a Flow is a tab switch with no route change, and starts from the old shared width',
    flowPath.endsWith(PATH) && near(flowStart, 276), { flowPath, flowStart })
  await setWidth(p, SHELL_BAR, W.flow)
  await rail(p, 'channels')
  ok('W2b Flow set, Channels keeps its own', near(await leftWidth(p), W.channel), { w: await leftWidth(p) })

  await rail(p, 'calendar')
  const calStart = await leftWidth(p)
  ok('W3a Calendar\'s months strip starts from the old shared width', near(calStart, 276), { calStart })
  await setWidth(p, CAL_BAR, W.calendar)
  ok('W3b Calendar set', near(await leftWidth(p), W.calendar), { w: await leftWidth(p) })
  ok('W5 on Calendar the shell\'s sidebar divider is gone', (await p.$(SHELL_BAR)) === null)

  const seen = {}
  await rail(p, 'channels'); seen.channel = await leftWidth(p)
  await rail(p, 'calendar'); seen.calendar = await leftWidth(p)
  await rail(p, 'flow'); seen.flow = await leftWidth(p)
  await rail(p, 'calendar'); seen.calendar2 = await leftWidth(p)
  ok('W4 back and forth: each section shows its own width',
    near(seen.channel, W.channel) && near(seen.calendar, W.calendar) && near(seen.flow, W.flow) && near(seen.calendar2, W.calendar), seen)

  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(CAL_BAR, { timeout: NAV_TIMEOUT })
  await sleep(600)
  const r = { calendar: await leftWidth(p) }
  await rail(p, 'channels'); r.channel = await leftWidth(p)
  await rail(p, 'flow'); r.flow = await leftWidth(p)
  ok('R1 reload: each section shows its own width', near(r.calendar, W.calendar) && near(r.channel, W.channel) && near(r.flow, W.flow), r)

  const acct = account.pane_sizes || {}
  const frac = (v) => acct[v] && Math.round(acct[v].sidebar * 1440)
  ok('A1 the account holds one set per section', near(frac('channel'), W.channel) && near(frac('flow'), W.flow) && near(frac('calendar'), W.calendar),
    { puts: account.puts, acct })

  /* SIGN OUT, then sign in again on this browser */
  await p.evaluate(async () => {
    const pinia = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia
    await pinia?._s.get('session')?.logout()
  })
  await p.waitForFunction(() => location.pathname.endsWith('/login'), { timeout: NAV_TIMEOUT })
  await signIn(p, server.base, account.pane_sizes)
  const o = { channel: await leftWidth(p) }
  await rail(p, 'calendar'); o.calendar = await leftWidth(p)
  await rail(p, 'flow'); o.flow = await leftWidth(p)
  ok('O1 sign out + sign in: each section shows its own width', near(o.channel, W.channel) && near(o.calendar, W.calendar) && near(o.flow, W.flow), o)

  /* SIGN OUT, then ANOTHER MEMBER with no saved set signs in on this browser */
  await p.evaluate(async () => {
    const pinia = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia
    await pinia?._s.get('session')?.logout()
  })
  await p.waitForFunction(() => location.pathname.endsWith('/login'), { timeout: NAV_TIMEOUT })
  const left = await p.evaluate(() => JSON.parse(localStorage.getItem('spool.pane-widths') || '{}').views || null)
  await signIn(p, server.base, null, 'HUM-2')
  const x = { channel: await leftWidth(p) }
  await rail(p, 'calendar'); x.calendar = await leftWidth(p)
  await rail(p, 'flow'); x.flow = await leftWidth(p)
  ok('X1a another member: the sign-out left no widths, each section draws the default',
    left === null && near(x.channel, DEFAULT) && near(x.calendar, DEFAULT) && near(x.flow, DEFAULT), { left, ...x })
  const acctA = account.pane_sizes
  account.pane_sizes = null
  await rail(p, 'channels')
  await setWidth(p, SHELL_BAR, 308)
  const put = account.pane_sizes || {}
  ok('X1b its first drag PUTs only its own width', near(put.channel && Math.round(put.channel.sidebar * 1440), 308)
    && Object.keys(put).every((k) => k === 'channel'), put)
  await p.close()

  /* ANOTHER BROWSER: an empty profile; only the account knows the widths */
  const ctx = await browser.createBrowserContext()
  const q = await open(ctx, server.base, errors)
  const local = await q.evaluate(() => localStorage.getItem('spool.pane-widths'))
  await signIn(q, server.base, acctA)
  const b = { channel: await leftWidth(q) }
  await rail(q, 'calendar'); b.calendar = await leftWidth(q)
  await rail(q, 'flow'); b.flow = await leftWidth(q)
  ok('B1 another browser: each section shows its own width from the account',
    local === null && near(b.channel, W.channel) && near(b.calendar, W.calendar) && near(b.flow, W.flow), { local, ...b })
  await ctx.close()
  ok('no page error', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
