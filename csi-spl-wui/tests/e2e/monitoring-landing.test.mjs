// Spec 153 3.35 (SPL-6995; owner HUM-10, t1 b9e4d0f4, msg 84c89759: "the
// first tab when opening of the monitoring should be the lanes tab"). In a
// REAL browser, mock bundle, at 1440 and 390:
//
//   1  a workspace admin (staff, so it sees Lanes) opens /monitoring: it
//      lands on /monitoring/lanes, Lanes is the first tab of the bar and the
//      current one; a locale prefix is kept
//   2  CONTROL: a plain member does not see Lanes, so lands on
//      /monitoring/agents, the first tab it sees; no read the hub refuses
//   3  SPL-7045: a me read that never answers (mock spool.mock.me.hang)
//      still lands: on /monitoring/agents, the tab of a reader whose me read
//      failed, within the bound (MONITORING_ME_WAIT_MS, 10 s) plus slack,
//      never an empty body for good
//
// The mock me carries a role and permissions only (utils/act-as-mock.mjs),
// so the owner's side is played by role admin: monitoringStaff() reads the
// owner and an admin the same (unit test monitoring-tabs.test.mjs).
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-landing
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const VIEWPORTS = [
  { tag: '1440', vp: { width: 1440, height: 900 } },
  { tag: '390', vp: { width: 390, height: 844, isMobile: true, hasTouch: true } },
]
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const ADMIN = { 'spool.mock.me': JSON.stringify({ role: 'admin', permissions: ['topics.read'] }) }
const MEMBER = { 'spool.mock.me': JSON.stringify({ role: 'developer', permissions: ['topics.read'] }) }
const HUNG = { ...ADMIN, 'spool.mock.me.hang': 'true' }

async function open(browser, vp, path, seed) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, { 'spool.mock.session': SESSION, ...seed })
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  return { p, ctx, errors }
}

const at = (p, want, timeout = 15000) => p.waitForFunction((w) => location.pathname === w, { timeout }, want).then(() => true, () => false)
const where = (p) => p.evaluate(() => location.pathname)
/* the bar once its tab marked current is drawn: [tab id, aria-current] in order */
const bar = async (p, current) => {
  await p.waitForSelector(`[data-test=monitoring-tab-${current}][aria-current=page]`, { timeout: 15000 }).catch(() => null)
  return p.$$eval('[data-test=monitoring-tabs] a', (els) => els.map((e) => [e.getAttribute('data-test').slice('monitoring-tab-'.length), e.getAttribute('aria-current') || '']))
}
const refused = (p) => p.evaluate(() => globalThis.SPOOL_MOCK_403 || [])

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    /* 1 a reader who sees Lanes lands on it, Lanes first in the bar */
    {
      const { p, ctx, errors } = await open(browser, vp, '/monitoring', ADMIN)
      ok(`${tag} 1 admin: /monitoring lands on /monitoring/lanes`, await at(p, '/monitoring/lanes'), await where(p))
      const tabs = await bar(p, 'lanes')
      ok(`${tag} 1 admin: Lanes is the first tab and the current one, then Agents, Boxes, Events, Topics, File streams`,
        JSON.stringify(tabs) === JSON.stringify([['lanes', 'page'], ['agents', ''], ['boxes', ''], ['events', ''], ['topics', ''], ['file-streams', '']]), tabs)
      ok(`${tag} 1 admin: no page error`, errors.length === 0, errors)
      await ctx.close()
    }
    {
      const { p, ctx } = await open(browser, vp, '/fi/monitoring', ADMIN)
      ok(`${tag} 1 admin: /fi/monitoring lands on /fi/monitoring/lanes`, await at(p, '/fi/monitoring/lanes'), await where(p))
      await ctx.close()
    }
    /* 2 CONTROL: a plain member never sees Lanes, so lands on Agents */
    {
      const { p, ctx, errors } = await open(browser, vp, '/monitoring', MEMBER)
      ok(`${tag} 2 member: /monitoring lands on /monitoring/agents`, await at(p, '/monitoring/agents'), await where(p))
      const tabs = await bar(p, 'agents')
      ok(`${tag} 2 member: the bar is Agents (current), Boxes, Events, no Lanes`,
        JSON.stringify(tabs) === JSON.stringify([['agents', 'page'], ['boxes', ''], ['events', '']]), tabs)
      const no = (await refused(p)).filter((r) => r.includes('lanes'))
      ok(`${tag} 2 member: no lanes read the hub refuses`, no.length === 0, no)
      ok(`${tag} 2 member: no page error`, errors.length === 0, errors)
      await ctx.close()
    }
    /* 3 SPL-7045: the me read never answers; the wait is bounded */
    {
      const { p, ctx, errors } = await open(browser, vp, '/monitoring', HUNG)
      const t0 = Date.now()
      ok(`${tag} 3 hung me: /monitoring lands on /monitoring/agents within 10 s + 5 s slack`, await at(p, '/monitoring/agents', 15000), { path: await where(p), ms: Date.now() - t0 })
      const tabs = await bar(p, 'agents')
      ok(`${tag} 3 hung me: Agents is the current tab`, tabs.some(([id, cur]) => id === 'agents' && cur === 'page'), tabs)
      ok(`${tag} 3 hung me: no page error`, errors.length === 0, errors)
      await ctx.close()
    }
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `monitoring-landing: ${failed.length} of ${results.length} FAILED` : `monitoring-landing: all ${results.length} passed`)
process.exit(failed.length ? 1 : 0)
