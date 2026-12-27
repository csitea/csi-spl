// SPL-9799: a member of one workspace that is not the main page's signed in
// with the right password on the main page and read "This account has no
// access here yet": the page named its own apex tenant (t1) to the hub, and
// the hub refuses a non-member of a NAMED workspace (spec 010 FR-008). The
// social buttons named it too. The main page now names no workspace, so the
// hub binds the person's own one, and the tenant-host hop (activeElsewhere)
// takes them there, as it does a social sign-in.
//
// The mock bundle has no hub, so this page answers it: GET providers (google
// + password), and POST login as the hub does: a named t1 is refused 403
// not_allowed, no tenant binds the member's workspace (t=own9799), a wrong
// password is 401 invalid_credentials. The apex tenant t1 is set where the
// served /config.json puts it (window.__NUXT__.config.public), client only.
//   1. /login: the password POST names no tenant, no "no access" line shows,
//      the page leaves /login; the Google button's /start names no tenant
//   2. /login?tenant=t1 (an explicit choice): still sent, still refused,
//      the not_allowed line shows (CONTROL: the hub half did not change)
//   3. Do 4: a wrong password shows the same words with and without ?tenant=
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/login-apex-workspace.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const APEX = 't1'
const OWN = 'own9799'
const PW = 'right-password-9799'
let failed = 0
const ok = (name, cond, extra) => {
  if (cond) console.log(`  OK   ${name}`)
  else { failed++; console.log(`  FAIL ${name} ${JSON.stringify(extra ?? '')}`) }
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: { width: 1280, height: 900 }, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* What /config.json does on a served page: the apex tenant, client only. */
function runtimeTenant(tenant) {
  let held
  Object.defineProperty(window, '__NUXT__', {
    configurable: true,
    get: () => held,
    set: (v) => {
      held = new Proxy(v || {}, {
        set(t, k, val) {
          if (k === 'config' && val && val.public) val.public.tenant = tenant
          t[k] = val
          return true
        },
      })
    },
  })
}

const json = (req, status, body) => req.respond({ status, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(body) })

/** The hub's login answer for a body, as internal/auth/native.go gives it. */
function hubLogin(body) {
  if (body.password !== PW) return [401, { error: 'invalid_credentials', detail: 'email or password' }]
  if (body.tenant && body.tenant !== OWN) return [403, { error: 'not_allowed', detail: 'registrar refused' }]
  return [200, { v: 1, provider: 'password', sub: body.email, email: body.email, hum: 'HUM-9799', t: OWN, redirect: '/lobby' }]
}

/** A page on path, with the hub answered here; seen.logins = the login bodies. */
async function open(browser, base, path) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const seen = { logins: [], errors: [] }
  p.on('pageerror', (e) => seen.errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument(runtimeTenant, APEX)
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    const u = new URL(req.url())
    if (u.pathname.endsWith('/api/v1/auth/providers')) return json(req, 200, { providers: ['google'], native: true })
    if (u.pathname.endsWith('/api/v1/auth/login') && req.method() === 'POST') {
      let body = {}
      try { body = JSON.parse(req.postData() || '{}') } catch { /* empty */ }
      seen.logins.push(body)
      const [status, out] = hubLogin(body)
      return json(req, status, out)
    }
    if (u.pathname.endsWith('/api/v1/auth/login') && req.method() === 'OPTIONS') return json(req, 204, {})
    return req.continue()
  })
  await p.goto(`${base}${path}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=native-auth][data-native-auth=on]', { timeout: NAV_TIMEOUT })
  return { ctx, p, seen }
}

async function signIn(p, pw) {
  await p.type('[data-test=native-auth-email]', 'member@example.com')
  await p.type('[data-test=native-auth-password]', pw)
  await p.click('[data-test=native-auth-submit]')
}

const errorText = (p) => p.$eval('[data-test=native-auth-error]', (e) => e.textContent.trim()).catch(() => '')

const server = await startServer()
const browser = await launch()
let code = 0
try {
  {
    const { ctx, p, seen } = await open(browser, server.base, '/login')
    const google = await p.waitForSelector('[data-test=social-auth-google]', { timeout: 20000 }).then((h) => h.evaluate((a) => a.getAttribute('href'))).catch(() => '')
    const start = google ? new URL(google, server.base) : null
    ok('1: the Google button\'s /start names no workspace on the main page', start && start.pathname.endsWith('/google/start') && !start.searchParams.has('tenant'), google)
    await signIn(p, PW)
    await p.waitForFunction(() => !/\/login/.test(window.location.pathname), { timeout: 20000 }).catch(() => null)
    const login = seen.logins[0] || null
    ok('1: the password sign-in names no workspace on the main page', login && !('tenant' in login), seen.logins)
    ok('1: no "no access" line, the member signs in and leaves /login', !(await errorText(p)) && !/\/login/.test(new URL(p.url()).pathname), { url: p.url(), error: await errorText(p) })
    ok('1: no page error', seen.errors.length === 0, seen.errors)
    await ctx.close()
  }
  {
    const { ctx, p, seen } = await open(browser, server.base, `/login?tenant=${APEX}`)
    await signIn(p, PW)
    await p.waitForSelector('[data-test=native-auth-error]', { timeout: 20000 }).catch(() => null)
    const err = await errorText(p)
    ok('2: CONTROL an explicit ?tenant= is still sent and still refused', seen.logins[0]?.tenant === APEX && /no access here yet/.test(err), { logins: seen.logins, err })
    await ctx.close()
  }
  {
    const words = []
    for (const path of ['/login', `/login?tenant=${APEX}`]) {
      const { ctx, p } = await open(browser, server.base, path)
      await signIn(p, 'wrong-password-9799')
      await p.waitForSelector('[data-test=native-auth-error]', { timeout: 20000 }).catch(() => null)
      words.push(await errorText(p))
      await ctx.close()
    }
    ok('3: a wrong password reads the same with and without a workspace', words[0] && words[0] === words[1] && /wrong/i.test(words[0]), words)
  }
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
console.log(`\nlogin-apex-workspace: ${failed ? 'FAIL' : 'PASS'} (${failed} failed)`)
process.exit(code || (failed ? 1 : 0))
