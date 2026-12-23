// Workspace settings -> Token limits (SPL-9190, spec 192 row L9), proved in
// a REAL browser against the mock bundle (utils/vendor-limits.mjs plays
// GET /v1/vendor-limits: box-a grok limited, box-b claude expiring in 5 h,
// box-a claude in 2 days, a status row on box-c).
//
// Red controls:
//   1. a member without vendor_logins.manage is shown the section -> step 4
//      goes red (no nav entry, the URL shows one line and no table);
//   2. a limited or expiring row left unmarked -> step 1b goes red (its
//      data-alert reads no).
// Also: the entry right after AI vendors, the rows soonest first, relative
// times ("from now" / "ago"), no token or email on the page, no page error.
//
// Plant the defect and watch it go red: drop 'vendor-limits' from
// MOCK_GATED in utils/tenant-settings-nav.ts (step 4), or make rowMarks'
// alert always false in utils/vendor-limits.mjs (step 1b).
//
// Run:
//   pnpm run test:e2e vendor-limits
//   BASE_URL=<generated bundle> pnpm run test:e2e vendor-limits
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)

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
        defaultViewport: { width: 1400, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const attrs = (p, sel, a) => p.$$eval(sel, (els, a) => els.map((e) => e.getAttribute(a)), a)

/* hub permissions (csi-spl-api internal/rbac Defaults) */
const BIZ = { role: 'biz_owner', permissions: ['members.invite', 'members.roles', 'tenant.settings', 'keys.manage', 'audit.read', 'vendor_keys.manage', 'vendor_logins.manage'] }
const PO = { role: 'product_owner', permissions: BIZ.permissions.filter((x) => x !== 'vendor_logins.manage' && x !== 'vendor_keys.manage') }
const DEV = { role: 'developer', permissions: ['topics.read', 'notes.send', 'agents.command', 'channels.manage', 'docs.read', 'docs.write'] }

async function open(p, base, me) {
  await p.evaluate((me) => localStorage.setItem('spool.mock.me', JSON.stringify(me)), me)
  await p.goto(base + '/tenant-settings/vendor-limits', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=vlim-row], [data-test=vlim-forbidden]', { timeout: 15000 }).catch(() => null)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Owner', email: 'owner@example.com', t: 'mock' }))
  })

  // 1. a biz_owner with vendor_logins.manage: the entry right after AI vendors, the rows soonest first
  await open(p, server.base, BIZ)
  const nav = await attrs(p, '[data-test=tenant-settings-nav] a', 'data-test')
  const at = nav.indexOf('tenant-settings-nav-vendor-limits')
  ok('1 Token limits is in the nav, right after AI vendors', at > 0 && nav[at - 1] === 'tenant-settings-nav-ai-vendors', nav)
  const rows = await p.$$eval('[data-test=vlim-row]', (els) => els.map((e) => `${e.dataset.box}/${e.dataset.kind}/${e.dataset.alert}`))
  ok('1b four rows, soonest expiry or reset first', rows.join() === 'box-a/grok/yes,box-b/claude/yes,box-a/claude/no,box-c/agy/no', rows)

  // 2. the marks: limited now on grok, expires within 24 h on box-b claude
  const limited = await p.$$eval('[data-test=vlim-row][data-kind=grok] [data-test=vlim-limited]', (e) => e.length)
  const soon = await p.$$eval('[data-test=vlim-row][data-box=box-b][data-kind=claude] [data-test=vlim-soon]', (e) => e.length)
  const unmarked = await p.$$eval('[data-test=vlim-row][data-box=box-a][data-kind=claude] .vlim-mark', (e) => e.length)
  ok('2 a limited row and a row expiring within 24 h are marked; a 2-day row is not', limited === 1 && soon === 1 && unmarked === 0, { limited, soon, unmarked })

  // 3. relative times, and nothing secret on the page
  const grok = await p.$eval('[data-test=vlim-row][data-kind=grok]', (e) => e.innerText).catch(() => '')
  ok('3 relative times: the reset "2h 10m from now", the read "ago"', /2h 1\dm from now/.test(grok) && /\dm ago/.test(grok), { grok })
  const page = await p.$eval('[data-test=tenant-settings-vendor-limits]', (e) => e.innerText).catch(() => '')
  ok('3b no token, key or email on the page', !/sk-|token=|@/.test(page.replace(/Token/g, '')), { page: page.slice(0, 200) })

  // 4. without vendor_logins.manage: no entry; the URL shows one line and no table
  for (const [who, me] of [['a developer', DEV], ['a product owner', PO]]) {
    await open(p, server.base, me)
    const n = await attrs(p, '[data-test=tenant-settings-nav] a', 'data-test')
    ok(`4 ${who} does not see Token limits: no entry, no table, one line`, !n.includes('tenant-settings-nav-vendor-limits') &&
      !(await p.$('[data-test=vlim-table]')) && Boolean(await p.$('[data-test=vlim-forbidden]')), n)
  }
  await p.evaluate(() => localStorage.removeItem('spool.mock.me'))

  ok('5 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nvendor-limits: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
