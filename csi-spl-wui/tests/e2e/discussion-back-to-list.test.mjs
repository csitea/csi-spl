// SPL-9872 (a member's report): "With the Back arrow I leave the app
// completely", in an open discussion. Spec 087 section 3.5: Back in an open
// discussion shows its channel's list of discussions; only the next Back is
// what it was before the discussion opened.
//
// Each cell is a tab whose first page is about:blank (Chrome's start page):
// the entry opens a discussion, then Back, Forward, Back, and Back again.
//   click      the channel's list, a click on a card      home  the same from `/`
//   topic      a link with ?topic=                        message   /m/<msg_id>
//   old-link   /t/<task_id>                               reload    a reload in the open discussion
//   no-session a ?topic= link with no stored sign-in
//   notify     an alert opened from inside the app: Back returns to that page
//   issues     a link from Issues: a computer returns there, a phone to the list
//   feed       Issues, the channel's list, a click: the list, then Issues
//   two        two discussions opened one after the other: one Back is the list
//   closed     the discussion closed by its X: no dead Back on the list
//   reopened   closed by its X, another opened: the list once, not twice
// The last four run on a computer only (a phone shows one panel at a time).
//
// Measured on origin/master 497ac11d0d, mock bundle, n = 1: at 1440 the first
// Back left the app (about:blank) from click, home, topic, message, old-link,
// reload and no-session; at 820 and 390 no cell did.
//
// Run: BASE_URL=<generated mock bundle> node tests/e2e/discussion-back-to-list.test.mjs
// Narrow: ENTRIES=click,topic WIDTHS=1440
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const REPLY = '33333333-3333-4333-8333-333333333333'
const LIST = '/channel/lobby'
const SIZES = { 1440: 900, 820: 1180, 390: 844 }
const COLD = ['click', 'home', 'topic', 'message', 'old-link', 'reload', 'no-session']
const DESK_ONLY = ['feed', 'two', 'closed', 'reopened']
const ALL = [...COLD, 'notify', 'issues', ...DESK_ONLY]
const pick = (env, all) => (env ? env.split(',').filter((x) => all.includes(x)) : all)
const ENTRIES = pick(process.env.ENTRIES, ALL)
const WIDTHS = (process.env.WIDTHS || '1440,820,390').split(',').map(Number).filter((w) => SIZES[w])
const JOBS = Math.max(1, Number(process.env.CELL_JOBS) || 3)
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

const state = (p) => p.evaluate(() => {
  const level = Number(document.querySelector('.spool-shell')?.getAttribute('data-mobile-level') || 0)
  /* level 3 = the discussion is open, at every width */
  return { path: location.protocol === 'about:' ? 'about:blank' : location.pathname + location.search, open: level === 3, level }
}).catch(() => ({ path: 'about:blank', open: false, level: 0 }))
async function until(p, want, ms = 8000) {
  const t0 = Date.now()
  let s = await state(p)
  while (!want(s) && Date.now() - t0 < ms) { await sleep(100); s = await state(p) }
  await sleep(400)
  return state(p)
}
const load = async (p, url) => {
  await p.goto(url, { waitUntil: 'domcontentloaded' })
  await p.waitForSelector('.spool-shell, .login-landing-card', { timeout: NAV_TIMEOUT })
}
const push = (p, to) => p.evaluate((x) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(x), to)
/** Click the n-th card of the list on screen, then wait for its discussion. */
async function card(p, n = 0) {
  await p.waitForSelector('.spool-main .msg[data-msg-id]', { timeout: 15000 })
  await p.evaluate((i) => [...document.querySelectorAll('.spool-main .msg[data-msg-id]')].filter((e) => e.getBoundingClientRect().width > 0)[i]?.click(), n)
  return until(p, (s) => s.open && s.path.includes('topic='))
}
async function closeX(p) {
  await p.evaluate(() => [...document.querySelectorAll('[data-test=topic-pane-close]')].find((e) => e.getBoundingClientRect().width > 0)?.click())
  return until(p, (s) => !s.open && !s.path.includes('topic='))
}

async function enter(p, base, entry, phone) {
  if (['click', 'two', 'closed', 'reopened'].includes(entry)) await load(p, base + LIST)
  else if (entry === 'home') {
    await load(p, base + '/')
    if (phone) {
      await until(p, (s) => s.level === 1)
      await p.evaluate(() => [...document.querySelectorAll('#sidebar-panel-channels .nav-item')].find((e) => (e.getAttribute('href') || '').endsWith('/channel/lobby'))?.click())
    }
  } else if (entry === 'message') await load(p, `${base}/m/${REPLY}`)
  else if (entry === 'old-link') await load(p, `${base}/t/${TASK}`)
  else if (entry === 'notify' || entry === 'issues' || entry === 'feed') {
    await load(p, base + (entry === 'notify' ? '/channel/feedback' : '/issues'))
    await sleep(1000)
    await push(p, { notify: `/m/${REPLY}`, issues: `${LIST}?topic=${TASK}`, feed: LIST }[entry])
    if (entry === 'feed') await until(p, (s) => s.path === LIST)
  } else await load(p, `${base}${LIST}?topic=${TASK}`)
  if (['click', 'home', ...DESK_ONLY].includes(entry)) await card(p)
  if (entry === 'two') await card(p, 1)
  if (entry === 'closed' || entry === 'reopened') await closeX(p)
  if (entry === 'reopened') await card(p, 1)
  const s = await until(p, (x) => x.open || entry === 'closed')
  if (entry !== 'reload') return s
  await p.reload({ waitUntil: 'domcontentloaded' })
  return until(p, (x) => x.open)
}

const OUT = 'about:blank'
/** The page Back shows first, and (a computer) the one after it. */
function wanted(entry, phone) {
  if (entry === 'notify') return ['/channel/feedback', phone ? null : OUT]
  if (entry === 'issues') return phone ? [LIST, null] : ['/issues', OUT]
  if (entry === 'feed') return [LIST, '/issues']
  return [entry === 'home' && !phone ? '/lobby' : LIST, phone ? null : OUT]
}
const show = (s) => s.path.replace(/=.*/, '=') + (s.open ? '[open]' : '')

async function cell(browser, base, width, entry) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width <= 820
  const steps = []
  const step = async (how, want) => {
    await p[how]({ timeout: 4000 }).catch(() => null)
    const s = await until(p, want, 5000)
    steps.push(show(s))
    return want(s)
  }
  const at = (page) => (s) => !s.open && s.path.split('?')[0] === page && !s.path.includes('topic=')
  try {
    await p.setViewport({ width, height: SIZES[width], isMobile: phone, hasTouch: phone })
    if (entry !== 'no-session') await p.evaluateOnNewDocument((m) => {
      try { localStorage.setItem('spool.mock.session', JSON.stringify(m)); localStorage.setItem('spool.was-signed-in', '1') } catch { /* private mode */ }
    }, MEMBER)
    const s0 = await enter(p, base, entry, phone)
    steps.push(show(s0))
    if (entry === 'closed') return { pass: at(LIST)(s0) && await step('goBack', at(OUT)), steps }
    const isOpen = (s) => s.open && s.path === s0.path
    const [first, next] = wanted(entry, phone)
    const pass = isOpen(s0) && await step('goBack', at(first)) && await step('goForward', isOpen) &&
      await step('goBack', at(first)) && (!next || await step('goBack', at(next)))
    return { pass, steps }
  } catch (e) {
    return { pass: false, steps: [...steps, 'error: ' + e.message] }
  } finally { await ctx.close().catch(() => {}) }
}

const srv = await startServer()
const browser = await launch()
const todo = WIDTHS.flatMap((w) => ENTRIES.filter((e) => w > 820 || !DESK_ONLY.includes(e)).map((e) => [w, e]))
const out = []
try {
  let i = 0
  await Promise.all(Array.from({ length: JOBS }, async () => {
    while (i < todo.length) { const n = i++; out[n] = await cell(browser, srv.base, ...todo[n]) }
  }))
} finally {
  await browser.close().catch(() => {})
  await srv.stop()
}
todo.forEach(([w, e], n) => console.log(`  ${out[n].pass ? 'OK  ' : 'FAIL'} ${w} ${e} : ${out[n].steps.join(' -> ')}`))
const failed = out.filter((r) => !r.pass).length
console.log(`discussion-back-to-list: ${todo.length - failed}/${todo.length} passed`)
process.exit(failed ? 1 : 0)
