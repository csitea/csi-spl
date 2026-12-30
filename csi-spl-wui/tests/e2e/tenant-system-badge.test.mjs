// SPL-9006 (owner HUM-10, poll 33255a08 answer B: "Keep it, with a "system"
// badge and listed last"): the `system` workspace in the workspace switcher.
//
// The hub's order here puts `system` FIRST. In the desktop list (1440 px) and
// the phone sheet (390 px, and 360 / 412 px in fi, the longest badge word):
//   - `system` is the last row, the others keep the hub's order
//   - its row alone carries the badge, right after the name, inside the row
//   - with `system` as the current workspace the same holds
//   - CONTROL: a member without `system` sees no badge
//
// Run: BASE_URL=<generated bundle> node tests/e2e/tenant-system-badge.test.mjs
//   SHOT_DIR=<dir> also writes a light and a dark screenshot per width
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SYSTEM = { tenant_id: 'system', display_name: 'Repository docs' }
const OTHERS = [{ tenant_id: 't2', name: 'northwind' }, { tenant_id: 't1', name: 'globex' }, { tenant_id: 't3', name: 'initech' }]
const DESKTOP = { open: '[data-testid=tenant-switcher-select]', row: '[data-testid=tenant-switcher-option]' }
const PHONE = { open: '[data-testid=top-bar-tenant-box]', row: '[data-testid=top-bar-tenant-option]' }
const CASES = [
  { width: 1440, path: '/lobby', word: 'system', ui: DESKTOP },
  { width: 1440, path: '/fi/lobby', word: 'järjestelmä', ui: DESKTOP },
  { width: 390, path: '/', word: 'system', ui: PHONE },
  { width: 360, path: '/fi', word: 'järjestelmä', ui: PHONE },
  { width: 412, path: '/fi', word: 'järjestelmä', ui: PHONE },
]
const results = []
function check(name, pass, ev) {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const spec = process.env.PUPPETEER_CORE || createRequire(import.meta.url).resolve('puppeteer-core')
  const mod = await import(pathToFileURL(spec).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

const signIn = (p, tenants, active) => p.evaluate((tenants, active) => {
  const session = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
  session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: active, active_tenant: active, tenants })
}, tenants, active)

/* the listed rows, and where the badge sits against the name and the row */
const readRows = (p, sel) => p.evaluate((sel) => [...document.querySelectorAll(sel)].map((row) => {
  const badge = row.querySelector('[data-testid=system-ws-badge]')
  const out = { id: row.dataset.tenant, badge: badge ? badge.textContent.trim() : '' }
  if (!badge) return out
  const range = document.createRange()
  range.selectNodeContents(row.querySelector('.tb-tenant__row-name') || row.firstChild)
  const [n, b, r] = [range, badge, row].map((x) => x.getBoundingClientRect())
  return { ...out, gap: b.left - n.right, inside: b.right <= r.right && b.top >= r.top && b.bottom <= r.bottom, whole: badge.scrollWidth <= badge.clientWidth + 1 }
}), sel)

async function openAs(p, c, tenants, active) {
  await p.goto('about:blank')
  await p.goto(c.url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(c.ui.open, { visible: true, timeout: NAV_TIMEOUT })
  await signIn(p, tenants, active)
  await p.waitForFunction((sel, names) => names.includes((document.querySelector(sel).value || document.querySelector(sel).textContent).trim()), { timeout: 15000 }, c.ui.open, tenants.filter((t) => t.tenant_id === active).map((t) => t.display_name || t.name))
  await p.click(c.ui.open)
  await p.waitForSelector(c.ui.row, { visible: true, timeout: 15000 })
  return readRows(p, c.ui.row)
}

async function shoot(p, c) {
  if (!process.env.SHOT_DIR) return
  for (const theme of ['light', 'dark']) {
    await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
    await p.screenshot({ path: `${process.env.SHOT_DIR}/system-badge-${c.width}${c.path.startsWith('/fi') ? '-fi' : ''}-${theme}.png` })
  }
}

async function runCase(p, c) {
  const tag = `${c.width}px ${c.path}`
  await p.setViewport({ width: c.width, height: 800, isMobile: c.ui === PHONE, hasTouch: c.ui === PHONE })
  for (const active of ['t1', 'system']) {
    const rows = await openAs(p, c, [SYSTEM, ...OTHERS], active)
    const last = rows.at(-1)
    check(`${tag}, current ${active}: system is last, the others keep the hub's order`, rows.map((r) => r.id).join() === 't2,t1,t3,system', rows.map((r) => r.id))
    check(`${tag}, current ${active}: only system has the badge "${c.word}"`, last.badge === c.word && rows.slice(0, -1).every((r) => !r.badge), rows.map((r) => r.badge))
    check(`${tag}, current ${active}: the badge is right after the name, whole, inside the row`, last.gap >= 4 && last.gap <= 14 && last.inside && last.whole, last)
    check(`${tag}, current ${active}: no horizontal scroll`, await p.evaluate(() => document.scrollingElement.scrollWidth <= window.innerWidth))
    if (active === 't1') await shoot(p, c)
  }
  const plain = await openAs(p, c, OTHERS, 't1')
  check(`${tag}: CONTROL a member without system sees no badge`, plain.length === 3 && plain.every((r) => !r.badge), plain)
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const c of CASES) {
    /* its own context: the app remembers the last locale and would redirect */
    const ctx = await browser.createBrowserContext()
    await runCase(await ctx.newPage(), { ...c, url: server.base + c.path })
    await ctx.close()
  }
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntenant-system-badge: ${results.length - failed.length}/${results.length} passed`)
process.exit(code || (failed.length ? 1 : 0))
