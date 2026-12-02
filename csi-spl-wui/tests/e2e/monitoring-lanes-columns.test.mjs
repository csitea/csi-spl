// Spec 153 3.36 (SPL-6996; owner HUM-10, t1 5b4dde68, msgs d9cca925,
// b7ef1f20, 7e138740, 53805809, b44fd055 and 642afed7): the Lanes table's
// columns on a desktop, in a REAL browser, mock bundle (operator admin): C202.
//
//   L1  1280 / 1920: the first header and the first cell of a row are the
//       Workspace; the last header and the last cell are the Scope
//   L2  the Box value and the prio value of one row sit close: from the end
//       of the box's text to the start of the prio's text is at most GAP px
//   L3  the State value and the Position value of a queued row: the same
//   L4  the Position header reads "pos"
//   L5  the Issues cell of the lane with many keys (mock 'many_keys', 12
//       keys) is at most 30 % of the viewport's width, and every key shows
//       (none cut: each key's box is inside the cell)
//   L6  two neighbouring rows have different backgrounds, the Event log's
//       pair: the odd row has no fill, the even one --color-row-alt; dark
//       and light theme
//
// GAP = 40 px: the two cells' paddings (8 + 8 px) plus at most 24 px of the
// first column left over past its value: the Box, prio, State and pos
// filters are 3.5 rem (56 px) wide, so a column is never much wider than its
// header, its filter or its longest value ("box-a", "queued"). Rows whose
// cell is a dash (a queued row has no box) are not measured: the band there
// is the column's own width. Measured on base 340f177e8 (mock 'queue'): Box
// to prio 140 px, State to pos 113 px, the 5 rem filter min-width under
// every name plus the prio's and the position's end-aligned numbers.
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-columns
//
// RED CONTROL (base 340f177e8): L1 (agent first, workspace last), L2 and L3
// (the gaps are > 100 px), L4 ("Position"), L5 (no many_keys mode: no row)
// and L6 (every row transparent) fail.
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'
import { LANES_MOCK_KEY } from '../../src/utils/monitoring-lanes.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const GAP = 40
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

const SIZES = [{ tag: '1280', vp: { width: 1280, height: 900 } }, { tag: '1920', vp: { width: 1920, height: 1080 } }]
const PATH = '/monitoring/lanes'
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })

async function open(browser, vp, mode) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  const seed = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: mode }
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, seed)
  await setPageViewport(p, vp)
  await p.goto(server.base + PATH + '?state=all&workspace=all', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=lanes-row]', { timeout: 15000 })
  return { p, ctx, errors }
}

/** the first and last header and cell, and the Position header's text */
const ends = (p) => p.evaluate(() => {
  const heads = [...document.querySelectorAll('[data-test=lanes-table] thead tr:first-child th')]
  const row = document.querySelector('[data-test=lanes-row]')
  const cells = [...row.children]
  const pos = document.querySelector('[data-test=lanes-col-position]')
  return {
    firstHead: heads[0] && heads[0].getAttribute('data-test'), lastHead: heads.at(-1) && heads.at(-1).textContent.trim(),
    firstCell: cells[0].getAttribute('data-test'), lastCell: cells.at(-1).getAttribute('data-test'),
    pos: pos ? pos.textContent.replace(/[▲▼]/g, '').trim() : null,
  }
})

/** per row: from the end of cell a's text to the start of cell b's (both hold a value, not a dash) */
const gaps = (p, a, b) => p.evaluate((a, b) => {
  /* a control (the queued prio's select) is measured by its own box; text by its line box */
  const text = (el) => {
    const ctl = el.querySelector('select')
    if (ctl) return ctl.getBoundingClientRect()
    const r = document.createRange()
    r.selectNodeContents(el.querySelector('span, button') || el)
    return r.getBoundingClientRect()
  }
  return [...document.querySelectorAll('[data-test=lanes-row]')].flatMap((row) => {
    const x = row.querySelector(`[data-test=${a}]`)
    const y = row.querySelector(`[data-test=${b}]`)
    if (!x || !y || [x, y].some((c) => !c.textContent.trim() || c.textContent.trim() === '—')) return []
    return [{ lane: row.getAttribute('data-lane'), gap: Math.round(text(y).left - text(x).right) }]
  })
}, a, b)

/** the many-keys lane's Issues cell against the viewport, and keys cut off */
const issues = (p) => p.evaluate(() => {
  const cell = [...document.querySelectorAll('[data-test=lanes-row]')].map((r) => r.querySelector('[data-test=lanes-issues]'))
    .sort((x, y) => y.querySelectorAll('.ln-issue').length - x.querySelectorAll('.ln-issue').length)[0]
  const c = cell.getBoundingClientRect()
  const keys = [...cell.querySelectorAll('.ln-issue')]
  const cut = keys.filter((k) => { const b = k.getBoundingClientRect(); return b.width === 0 || b.left < c.left - 0.5 || b.right > c.right + 0.5 }).length
  return { width: Math.round(c.width), vw: window.innerWidth, keys: keys.length, cut }
})

/** the first two rows' fills and the theme's --color-row-alt, resolved through a probe */
const fills = (p, theme) => p.evaluate((theme) => {
  document.documentElement.setAttribute('data-theme', theme)
  const probe = document.createElement('div')
  probe.style.background = 'var(--color-row-alt)'
  document.body.appendChild(probe)
  const alt = getComputedStyle(probe).backgroundColor
  probe.remove()
  const rows = [...document.querySelectorAll('[data-test=lanes-row]')].slice(0, 2).map((r) => getComputedStyle(r).backgroundColor)
  return { rows, alt }
}, theme)

let server
const browser = await launch()
try {
  server = await startServer()
  for (const { tag, vp } of SIZES) {
    const q = await open(browser, vp, 'queue')
    const e = await ends(q.p)
    ok(`L1 ${tag}: Workspace is the first header and the first cell`, e.firstHead === 'lanes-col-workspace' && e.firstCell === 'lanes-workspace', e)
    ok(`L1b ${tag}: Scope is the last header and the last cell`, e.lastCell === 'lanes-scope' && /scope/i.test(e.lastHead), e)
    const bp = await gaps(q.p, 'lanes-box', 'lanes-priority')
    ok(`L2 ${tag}: Box and prio sit at most ${GAP} px apart`, bp.length > 0 && bp.every((g) => g.gap <= GAP), bp)
    const sp = await gaps(q.p, 'lanes-state', 'lanes-position')
    ok(`L3 ${tag}: State and pos sit at most ${GAP} px apart`, sp.length > 0 && sp.every((g) => g.gap <= GAP), sp)
    ok(`L4 ${tag}: the Position header reads "pos"`, e.pos === 'pos', e)
    for (const theme of ['dark', 'light']) {
      const f = await fills(q.p, theme)
      ok(`L6 ${tag} ${theme}: neighbouring rows alternate as the Event log's (none, then --color-row-alt)`, f.rows.length === 2 && f.rows[0] === 'rgba(0, 0, 0, 0)' && f.rows[1] === f.alt, f)
    }
    ok(`L7 ${tag}: no page error`, q.errors.length === 0, q.errors)
    await q.ctx.close()

    const k = await open(browser, vp, 'many_keys')
    const i = await issues(k.p)
    ok(`L5 ${tag}: the Issues cell of a lane with ${i.keys} keys is at most 30 % of the viewport`, i.keys >= 12 && i.width <= 0.3 * i.vw + 0.5, i)
    ok(`L5b ${tag}: every key shows inside it`, i.keys >= 12 && i.cut === 0, i)
    if (process.env.SHOT_DIR) await k.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-columns-${tag}.png`, fullPage: true })
    await k.ctx.close()
  }
} finally {
  await browser.close()
  if (server) await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(`\n${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
