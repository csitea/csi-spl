// SPL-9407: the hop from the apex to a workspace the page's CSP does not name.
//
// The served connect-src lists the mapped tenant hosts, and a hidden workspace
// is never listed by name. The boot hop used to probe <host>/build.json from
// the page, so the browser refused the probe and "the address is not ready
// yet" stayed for ever although the host was up. Now the hub is asked
// (GET /v1/view/host/{tenant}).
//
// One browser, three hosts answered by request interception: the apex (the
// real bundle, under a CSP that omits the workspace's host), the hub api and
// the workspace's host.
//   - CONTROL: under that CSP the page itself cannot reach the host
//   - signed in, the host up: the page ends on the host
//   - signed in, the host not up: the waiting page, no hop; up later: the hop
//   - signed out with ?tenant=: stays on the sign-in page; after the sign-in
//     it ends in the workspace, on the page asked for
//   - an old apex link of a topic of that workspace: the same topic there
//   - a workspace the caller is not in: no hop, no waiting page
//
// Run:
//   node tests/e2e/tenant-host-hop-csp.test.mjs
//   BASE_URL=http://127.0.0.1:3000 node tests/e2e/tenant-host-hop-csp.test.mjs
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WAIT = 15000
const APEX = 'https://app.example'
const API = 'https://api.app.example'
const WS = 'ws-hidden-01'
const WS_HOST = `https://${WS}.app.example`
const TOPIC = '0b8a6a52-6c1e-4f5e-9d1e-2c7b7f5e8a11'
const CSP = `connect-src 'self' ${API} wss://api.app.example`
const CONFIG = { apiBase: API, authBase: API, siteUrl: APEX, tenant: 't1', tenantHosts: '1' }
const CLAIMS = { p: 'google', hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: WS, tenants: [{ tenant_id: WS }] }

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

/* The mock bundle becomes a deployed one (it then reads /config.json), and the
   30 s between two asks becomes 200 ms. */
function deployed() {
  let held
  Object.defineProperty(window, '__NUXT__', {
    configurable: true,
    get: () => held,
    set: (v) => {
      held = new Proxy(v || {}, {
        set(t, k, val) {
          if (k === 'config' && val && val.public) val.public.useMock = '0'
          t[k] = val
          return true
        },
      })
    },
  })
  const real = window.setTimeout
  window.setTimeout = (fn, ms, ...a) => real(fn, ms === 30000 ? 200 : ms, ...a)
}

const json = (status, body) => ({
  status,
  contentType: 'application/json',
  headers: { 'access-control-allow-origin': APEX, 'access-control-allow-credentials': 'true', 'access-control-allow-headers': 'content-type,x-locale,x-spool-tenant,authorization', 'access-control-allow-methods': 'GET,POST,PUT,PATCH,DELETE,OPTIONS' },
  body: JSON.stringify(body),
})

function hubAnswer(req, hub) {
  const path = new URL(req.url()).pathname
  if (req.method() === 'OPTIONS') return json(204, {})
  if (path === '/api/v1/auth/session') return hub.signedIn ? json(200, hub.claims || CLAIMS) : json(200, { signed_in: false })
  if (path.startsWith('/v1/view/host/')) {
    hub.asked.push(path)
    if (!hub.signedIn) return json(401, { error: 'view_door' })
    return path === `/v1/view/host/${WS}` ? json(200, { tenant: WS, host: hub.host }) : json(404, { error: 'not_found' })
  }
  if (path === `/v1/view/locate/${TOPIC}` && hub.signedIn) return json(200, { id: TOPIC, tenant: WS })
  return json(hub.signedIn ? 403 : 401, { error: 'not_member' })
}

async function apexAnswer(req, base) {
  const u = new URL(req.url())
  if (u.pathname === '/config.json') return json(200, CONFIG)
  const res = await fetch(base + u.pathname + u.search, { redirect: 'manual' })
  const headers = { 'content-security-policy': CSP }
  for (const k of ['content-type', 'location']) if (res.headers.get(k)) headers[k] = res.headers.get(k)
  return { status: res.status, headers, body: Buffer.from(await res.arrayBuffer()) }
}

async function open(browser, base, hub) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setRequestInterception(true)
  await p.evaluateOnNewDocument(deployed)
  hub.asked = []
  hub.reached = []
  p.on('request', (req) => {
    const { origin } = new URL(req.url())
    const answer = async () => {
      if (origin === APEX) return apexAnswer(req, base)
      if (origin === API) return hubAnswer(req, hub)
      if (origin === WS_HOST) {
        hub.reached.push(req.url())
        return { status: 200, contentType: 'text/html', body: '<h1 id="workspace">the workspace</h1>' }
      }
      return null
    }
    answer().then((a) => (a ? req.respond(a) : req.abort())).catch(() => req.abort().catch(() => {}))
  })
  return { p, close: () => ctx.close() }
}

const go = (p, path) => p.goto(APEX + path, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
const seen = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: WAIT }).then(() => true, () => false)
const landed = (p) => seen(p, '#workspace')
const waiting = (p) => p.$('[data-test=tenant-host-preparing]').then(Boolean)

async function hostUp(browser, base) {
  const hub = { signedIn: true, host: 'ready' }
  const { p, close } = await open(browser, base, hub)
  await go(p, '/')
  const ok = await landed(p)
  check('signed in, the host up but not in the CSP: the page ends in the workspace', ok && p.url() === `${WS_HOST}/`, { url: p.url(), waiting: await waiting(p), asked: hub.asked.length })
  await close()
}

async function hostDown(browser, base) {
  const hub = { signedIn: true, host: 'waiting' }
  const { p, close } = await open(browser, base, hub)
  await go(p, '/')
  const shown = await seen(p, '[data-test=tenant-host-preparing]')
  const asks = hub.asked.length
  await p.waitForRequest((r) => r.url().includes('/v1/view/host/'), { timeout: WAIT }).catch(() => null)
  check('signed in, the host not up: the waiting page, asked again, no hop', shown && hub.asked.length > asks && new URL(p.url()).origin === APEX && hub.reached.length === 0, { url: p.url(), asked: hub.asked.length })
  const blocked = await p.evaluate(async (host) => {
    const hit = new Promise((r) => document.addEventListener('securitypolicyviolation', (e) => r(e.violatedDirective), { once: true }))
    const got = await fetch(`${host}/control`, { mode: 'no-cors' }).then(() => 'reached', () => 'refused')
    return got === 'refused' ? hit : got
  }, WS_HOST)
  check('CONTROL: under this CSP the page itself cannot reach the host', blocked === 'connect-src', { blocked })
  hub.host = 'ready'
  check('the host comes up: the open page goes there', await landed(p), { url: p.url() })
  await close()
}

async function signInReturn(browser, base) {
  const hub = { signedIn: false, host: 'ready' }
  const { p, close } = await open(browser, base, hub)
  await go(p, `/login?tenant=${WS}&redirect=%2Fissues`)
  const form = await seen(p, '.login-card')
  await p.waitForFunction(() => document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('session')?.state === 'out', { timeout: WAIT }).catch(() => null)
  check('signed out with ?tenant=: the sign-in page stays, uncovered', form && !(await waiting(p)) && new URL(p.url()).origin === APEX, { url: p.url() })
  hub.signedIn = true
  await p.evaluate(() => { void document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').probe() })
  check('after the sign-in it ends in the workspace, on the page asked for', (await landed(p)) && p.url() === `${WS_HOST}/issues`, { url: p.url() })
  await close()
}

async function oldLink(browser, base) {
  const { p, close } = await open(browser, base, { signedIn: true, host: 'ready', claims: { ...CLAIMS, t: 't1', tenants: [{ tenant_id: 't1' }, { tenant_id: WS }] } })
  await go(p, `/t/${TOPIC}`)
  check('an old apex link of a topic of that workspace: the same topic there', (await landed(p)) && p.url() === `${WS_HOST}/t/${TOPIC}`, { url: p.url() })
  await close()
}

async function notMine(browser, base) {
  const hub = { signedIn: true, host: 'waiting' }
  const { p, close } = await open(browser, base, hub)
  await go(p, '/?tenant=not-mine')
  /* the page falls back to the caller's own workspace, never to the other one */
  const shown = await seen(p, '[data-test=tenant-host-preparing]')
  const host = shown ? await p.$eval('[data-test=tenant-host-preparing]', (e) => e.getAttribute('data-host')) : ''
  check('a workspace the caller is not in: no hop there, nothing said about it', host === new URL(WS_HOST).host && new URL(p.url()).origin === APEX, { host, url: p.url() })
  await close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const run of [hostUp, hostDown, signInReturn, oldLink, notMine]) await run(browser, server.base)
} catch (e) {
  check('harness', false, String((e && e.stack) || e))
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntenant-host-hop-csp: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
