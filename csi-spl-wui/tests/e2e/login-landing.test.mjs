// SPL-9799, specs/026 section 3: where a sign-in on the main page that names
// no workspace ends up, for the password way and the social way alike: the
// workspace used last, else the main one, else the first.
//
// The hub decides, and the hub test (internal/auth/sign_in_landing_test.go)
// holds it to testdata/sign_in_landing.json. This test reads the SAME file and
// gives the page those answers, so it proves the other half: the page takes
// the reader to that workspace's address. The page is served as
// https://main.example.test (workspace addresses on) from the mock bundle by
// answering every request here; nothing leaves the machine.
//   password: POST login answers t=<lands>; social: the callback's return is
//   the main page, with ?tenant=<lands> unless it is the main one.
//   A workspace the page NAMES to the hub (the login body, the Google
//   button's /start) is answered as the hub answers it: 403 for one the person
//   is no member of, else that one. So a page that names the main one for
//   everybody, as it did before the fix, fails the cases here.
//   CONTROL: the answers of the hub before the fix (no t, no ?tenant=) leave
//   the reader on the main page.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/login-landing.test.mjs
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const HOP_MS = 20000
const STAY_MS = 3000
const SITE = 'main.example.test'
const { cases } = JSON.parse(readFileSync(new URL('../../../csi-spl-api/src/go/spool-hub-api/internal/auth/testdata/sign_in_landing.json', import.meta.url), 'utf8'))
let failed = 0
let slowestHop = 0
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

/* What /config.json does on a served page: workspace addresses on, client only. */
function runtimeConfig(site) {
  let held
  Object.defineProperty(window, '__NUXT__', {
    configurable: true,
    get: () => held,
    set: (v) => {
      held = new Proxy(v || {}, {
        set(t, k, val) {
          if (k === 'config' && val && val.public) Object.assign(val.public, { tenant: 'main', tenantHosts: '1', siteUrl: 'https://' + site })
          t[k] = val
          return true
        },
      })
    },
  })
}

const json = (req, status, body) => req.respond({ status, contentType: 'application/json', body: JSON.stringify(body) })
/** Where the hub lands case c when the page names a workspace: null = refused (010 FR-008). */
const landsNaming = (c, named) => (!named ? c.lands : c.seats.includes(named) ? named : null)
const hostOf = (tenant) => (!tenant || tenant === 'main' ? SITE : `${tenant}.${SITE}`)

/** Another workspace's address: reaching it is the result, its page is not needed. */
function answerElsewhere(req, u, seen) {
  if (req.isNavigationRequest()) seen.landed = u.hostname
  return req.respond({ status: 200, contentType: 'text/html', body: '<!doctype html><title>there</title><main>there</main>' })
}

/** The main page's requests: the hub's sign-in answers, else the bundle's files. */
async function answerMain(req, u, base, answer) {
  if (u.pathname.endsWith('/api/v1/auth/providers')) return json(req, 200, { providers: ['google'], native: true })
  if (u.pathname.endsWith('/api/v1/auth/login')) {
    const { redirect, tenant } = JSON.parse(req.postData() || '{}')
    const t = answer(tenant)
    if (t === null) return json(req, 403, { error: 'not_allowed', detail: 'registrar refused' })
    return json(req, 200, { v: 1, provider: 'password', sub: 'm', email: 'member@example.com', hum: 'HUM-9799', ...(t ? { t } : {}), redirect: redirect || '/' })
  }
  const res = await fetch(base + u.pathname + u.search)
  return req.respond({ status: res.status, contentType: res.headers.get('content-type') || 'text/plain', body: Buffer.from(await res.arrayBuffer()) })
}

/** A page on the main site at path; answer(named) = the workspace the hub's answer names, null = refused. */
async function open(browser, base, path, answer) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const seen = { landed: '' }
  await p.evaluateOnNewDocument(runtimeConfig, SITE)
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    const u = new URL(req.url())
    if (!u.protocol.startsWith('http')) return req.continue()
    if (u.hostname.endsWith('.' + SITE)) return answerElsewhere(req, u, seen)
    if (u.hostname !== SITE) return req.abort()
    /* a request the page dropped by leaving cannot be answered any more */
    return answerMain(req, u, base, answer).catch(() => req.abort().catch(() => null))
  })
  await p.goto(`https://${SITE}${path}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
  return { ctx, p, seen }
}

/**
 * Where the reader is: the other address once the page went there. To stay is
 * to leave /login and then ask nothing of another address for STAY_MS: every
 * hop starts with such a request (the last line prints the slowest one seen).
 */
async function whereTo(p, seen, want) {
  const start = Date.now()
  const first = await p.waitForFunction(() => document.querySelector('[data-test=native-auth-error]') ? 'refused' : !/\/login/.test(window.location.pathname) && document.querySelector('[data-pane=msgs], main') ? 'in' : '', { timeout: HOP_MS }).then((h) => h.jsonValue()).catch(() => '')
  if (first === 'refused') return 'refused: no access'
  if (want === SITE && !first && !seen.landed) return 'still on the sign-in page'
  const end = Date.now() + (want === SITE ? STAY_MS : HOP_MS)
  while (!seen.landed && Date.now() < end) await new Promise((r) => { setTimeout(r, 50) })
  if (seen.landed) slowestHop = Math.max(slowestHop, Date.now() - start)
  return seen.landed || new URL(p.url()).hostname
}

/** Signs in with a password; start = the workspace the Google button of that page names. */
async function byPassword(browser, base, c, answer, want) {
  const { ctx, p, seen } = await open(browser, base, '/login' + (c.redirect ? '?redirect=' + encodeURIComponent(c.redirect) : ''), answer)
  await p.waitForSelector('[data-test=native-auth][data-native-auth=on]', { timeout: NAV_TIMEOUT })
  const start = await p.waitForSelector('[data-test=social-auth-google]', { timeout: HOP_MS }).then((h) => h.evaluate((a) => new URL(a.href).searchParams.get('tenant') || ''))
  await p.type('[data-test=native-auth-email]', 'member@example.com')
  await p.type('[data-test=native-auth-password]', 'right-password-9799')
  await p.click('[data-test=native-auth-submit]')
  const at = await whereTo(p, seen, want)
  await ctx.close()
  return { at, start }
}

async function bySocial(browser, base, c, t, want) {
  if (t === null) return 'refused: no access'
  const back = (c.redirect || '/') + (t && t !== 'main' ? '?tenant=' + t : '')
  const { ctx, p, seen } = await open(browser, base, back, () => t)
  const at = await whereTo(p, seen, want)
  await ctx.close()
  return at
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const c of cases) {
    const want = hostOf(c.lands)
    const byPw = await byPassword(browser, server.base, c, (named) => landsNaming(c, named), want)
    ok(`password: ${c.name} -> ${c.lands || 'the main page'}`, byPw.at === want, byPw.at)
    const bySoc = await bySocial(browser, server.base, c, landsNaming(c, byPw.start), want)
    ok(`social: ${c.name} -> ${c.lands || 'the main page'}`, bySoc === want, bySoc)
  }
  const two = cases.find((c) => c.name.startsWith('two workspaces'))
  ok('CONTROL password: a hub that names no workspace leaves the reader on the main page', (await byPassword(browser, server.base, two, () => '', SITE)).at === SITE)
  ok('CONTROL social: a return that names no workspace stays on the main page', await bySocial(browser, server.base, two, '', SITE) === SITE)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
console.log(`\nlogin-landing: ${failed || code ? 'FAIL' : 'PASS'} (${failed} failed; slowest hop ${slowestHop} ms, a stay is watched for ${STAY_MS} ms)`)
process.exit(code || (failed ? 1 : 0))
