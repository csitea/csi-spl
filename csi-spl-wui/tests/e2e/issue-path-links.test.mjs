// SPL-10408 (HUM-10, t1 ca30bb92: "the links in the issues must be always
// clickable links"): /t/<uuid> and /m/<uuid> in an open issue's fields are
// links. The page runs on a made-up tenant host (https://<apex>, every request
// answered from the bundle), so a named workspace opens on that workspace's host.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-path-links
//   SHOT_DIR=<dir> ... keeps the screenshots there
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WAIT = Number(process.env.WAIT ?? 15000)
const APEX = 'https://spool-hub.example'
const ACME = 'https://acme.spool-hub.example'
const FAR = '12345678-1234-4234-8234-123456789012'
const NEAR = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' /* the mock's default discussion, linked to the issue: its title is on the page */
const ROWS = [{
  title: 'addresses',
  description: `from acme /t/${FAR}`,
  attr_context: `discussion acme /t/${FAR}`,
  attr_scope: `as agreed (/t/${NEAR}), then SPL-1 and https://example.com/a`,
  attr_acceptance: `/m/${FAR}, and \`/t/${FAR}\` stays`,
  attr_anchor: `Source: /t/${FAR}#${NEAR}.`,
  dod_ac: `other /t/${FAR}`,
}]
const WANT = {
  attr_context: ['discussion acme Discussion · Acme Oy', [`${ACME}/t/${FAR}`]],
  attr_scope: ['as agreed (Welcome to #lobby. This is the lde mock feed.), then SPL-1 and https://example.com/a', [NEAR, '/issues?issue=SPL-1', 'https://example.com/a']],
  attr_acceptance: [`Message · Home, and /t/${FAR} stays`, [`${APEX}/m/${FAR}`]],
  attr_anchor: ['Source: Message · Home.', [`${APEX}/t/${FAR}#${NEAR}`]],
  dod_ac: ['other Discussion · Home', [`${APEX}/t/${FAR}`]],
}
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

/* What /config.json does on a served page: tenant hosts on, client only. */
function tenantHosts(site, rows) {
  let held
  Object.defineProperty(window, '__NUXT__', {
    configurable: true,
    get: () => held,
    set: (v) => {
      held = new Proxy(v || {}, {
        set(t, k, val) {
          if (k === 'config' && val && val.public) Object.assign(val.public, { tenantHosts: '1', siteUrl: site, tenant: 't1' })
          t[k] = val
          return true
        },
      })
    },
  })
  const tenants = [{ tenant_id: 't1', display_name: 'Home' }, { tenant_id: 'acme', display_name: 'Acme Oy' }]
  localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1', tenants }))
  localStorage.setItem('spool.mock.issues-due', rows)
}

/* every request of the made-up hosts is answered by the served bundle */
async function fromBundle(req, base) {
  const u = new URL(req.url())
  if (!u.hostname.endsWith('spool-hub.example')) return req.continue()
  try {
    const res = await fetch(base + u.pathname + u.search)
    await req.respond({ status: res.status, contentType: res.headers.get('content-type') || 'text/plain', body: Buffer.from(await res.arrayBuffer()) })
  } catch { await req.abort().catch(() => {}) }
}

const row = (f) => `[data-test=issues-fields] [data-field=${f}]`
const look = (p) => p.evaluate(() => ({
  rows: Object.fromEntries([...document.querySelectorAll('[data-test=issues-fields] [data-field]')].map((r) => [r.dataset.field, {
    text: r.querySelector('dd').textContent.trim(),
    links: [...r.querySelectorAll('dd a')].map((a) => ({ href: a.href, title: a.title })),
  }])),
  desc: document.querySelector('[data-test=issues-description] a')?.href,
  xScroll: document.documentElement.scrollWidth > window.innerWidth,
}))

async function widthCase(browser, base, width) {
  const vp = { width, height: 844, isMobile: width < 800, hasTouch: width < 800 }
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await setPageViewport(p, vp)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.setRequestInterception(true)
  p.on('request', (req) => void fromBundle(req, base))
  await p.evaluateOnNewDocument(tenantHosts, APEX, JSON.stringify(ROWS))
  await p.goto(`${APEX}/issues?issue=SPL-2`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector(row('attr_scope'), { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForFunction((s) => document.querySelector(`${s} dd`).textContent.includes('Welcome'), { timeout: WAIT }, row('attr_scope')).catch(() => {})
  const m = await look(p)
  for (const [f, [text, hrefs]] of Object.entries(WANT)) {
    const got = m.rows[f] || { links: [] }
    ok(`1 ${width} ${f}: reads and links as written`, got.text === text && got.links.length === hrefs.length
      && hrefs.every((h, i) => got.links[i].href.includes(h) && (f === 'attr_scope' && i > 0 || got.links[i].title === got.links[i].href)), got)
  }
  ok(`2 ${width}: the description links too; the page does not scroll sideways`, m.desc === `${ACME}/t/${FAR}` && !m.xScroll, { desc: m.desc, xScroll: m.xScroll })
  await (await p.$('[data-test=issues-fields]')).evaluate((e) => e.scrollIntoView())
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/issue-path-links-${width}.png` })

  const act = (sel) => (vp.hasTouch ? p.tap(sel) : p.click(sel)).catch(() => {})
  const at = (part) => p.waitForFunction((s) => window.location.href.includes(s), { timeout: WAIT }, part).then(() => true, () => false)
  await act(`${row('attr_scope')} dd a`)
  const opened = await at(`/channel/lobby?topic=${NEAR}`)
  const url = p.url()
  await p.goBack()
  const back = await at('/issues?issue=SPL-2') && await p.waitForSelector(row('attr_context'), { visible: true, timeout: WAIT }).then(() => true, () => false)
  ok(`3 ${width}: a click opens the discussion, Back returns to the issue`, opened && back, { url, back: p.url() })

  await act(`${row('dod_checks')} dd`)
  const raw = await p.waitForSelector('[data-test=issues-edit-dod_checks]', { visible: true, timeout: WAIT }).then(() => true, () => false)
  await act(`${row('attr_context')} dt`)
  await p.evaluate((s) => document.querySelector(`${s} dd [role=button]`).focus(), row('attr_context'))
  await p.keyboard.press('Enter')
  const typed = await p.waitForSelector('[data-test=issues-edit-attr_context]', { visible: true, timeout: WAIT }).then((e) => e.evaluate((x) => x.value), () => '')
  ok(`4 ${width}: a field that is edited shows its text as stored`, raw && typed === ROWS[0].attr_context, typed)
  await p.keyboard.press('Escape')
  await act(`${row('attr_anchor')} dt`)

  await p.waitForSelector(`${row('attr_context')} dd a`, { visible: true, timeout: WAIT }).catch(() => {})
  await act(`${row('attr_context')} dd a`)
  ok(`5 ${width}: a click on the other workspace's address opens it on that host`, await at(`${ACME}/`), p.url())
  ok(`6 ${width}: no page errors`, errors.length === 0, errors)
  await ctx.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const w of [360, 1280]) await widthCase(browser, server.base, w)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
