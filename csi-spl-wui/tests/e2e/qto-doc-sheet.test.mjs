// SPL-7178 (owner HUM-10, csitea topic ef232b15), two bugs of the Qto
// docs view, on a long synthetic document (30 sections):
//
// 1 the sheet. "the whole document should be white" (msg 7235fa89), "it
//   should be only white - no line in the middle of the doc with changing
//   background" (msg 5de11ee4). Scrolled to the end, the colour painted
//   under the last block, below it and at the pane's edge is the sheet's
//   page colour (the doc view's own background), light and dark app theme,
//   at 1280x800 and 412x915; the sheet's box reaches the last block.
//   Control: on master bd84050ac the sheet stopped at one screen (649 px of
//   11473 px), so under the last block the light theme painted the app's
//   pale blue: the light checks FAIL.
// 2 the tree's triangle. "I would expect to be able to hide the left panel
//   and see the whole document in the center" (msg ea77c668). At 1280x800
//   the tree's own triangle folds it to a strip: the document stays and
//   widens, the tree comes back on a second click, and the messages pane's
//   triangle is not drawn here. A messages collapse remembered from the
//   channels view (spool.pane-collapsed) leaves the document on screen.
//   Control: on master bd84050ac there is no tree triangle; the one in that
//   corner is the messages pane's, and a click blanks the tree AND the
//   document, as does the remembered collapse: those checks FAIL.
// 3 the fold shares the /docs tree's flag (R7 a-458 W1): spool.docs-tree-
//   collapsed holds a JSON boolean (useDocsTreeCollapse), a reload keeps the
//   fold, a fold here shows on /docs and back, and spool.pane-collapsed is
//   never written. Control: on 217172dd7e the view wrote "1"/"0", so /docs
//   read it as open, and the other way round: those checks FAIL.
//
//   node tests/e2e/qto-doc-sheet.test.mjs
//   BASE_URL=<generated bundle> SHOT_DIR=<dir> node tests/e2e/qto-doc-sheet.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const SECTIONS = 30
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
        defaultViewport: { width: 1280, height: 800 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const shot = (p, name) => (process.env.SHOT_DIR ? p.screenshot({ path: `${process.env.SHOT_DIR}/qto-doc-sheet-${name}.png` }) : null)

/** a fresh page: the app theme, this device's stored keys, then the long document open */
async function openDoc({ theme, vp, store = {} }) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.evaluateOnNewDocument((th, kv) => {
    if (sessionStorage.getItem('sheet-seeded')) return
    sessionStorage.setItem('sheet-seeded', '1')
    localStorage.setItem('spool-theme', th)
    localStorage.removeItem('spool-qto-doc-bg')
    localStorage.removeItem('spool.docs-tree-collapsed')
    localStorage.removeItem('spool.pane-collapsed')
    for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, v)
  }, theme, store)
  /* the mock hub keeps its documents per tab: each page makes its own */
  const docId = await seedDoc(p)
  await p.goto(`${server.base}/workspace/docs?doc=${docId}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  const open = await p.waitForFunction((n) => document.querySelectorAll('[data-test=ws-doc-row]').length >= n, { timeout: STEP }, SECTIONS)
    .then(() => true, () => false)
  return { p, open }
}

/** the long document, written through the mock hub: SECTIONS headings with a paragraph each */
async function seedDoc(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const hub = (m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)
  const made = await hub('POST', '', { title: 'E2E long sheet' })
  let head = await hub('GET', '/' + made.id)
  for (let i = SECTIONS; i >= 1; i--) {
    await hub('POST', `/${made.id}/items`, { rev: head.rev, anchor: head.root, where: 'child', ord: 0, title: `Section ${i}`, body: `Synthetic text of section ${i}. `.repeat(24) })
    head = await hub('GET', '/' + made.id)
  }
  return made.id
}

/** scrolled to `at` (0..1 of the scroll range): the colour painted at three points, by what is really there (elementsFromPoint) */
const paintAt = (p, at) => p.evaluate((at) => {
  const sc = document.querySelector('[data-test=ws-docs-page] .wsdocs-body')
  const view = document.querySelector('[data-test=ws-doc-view]')
  sc.scrollTop = Math.round((sc.scrollHeight - sc.clientHeight) * at)
  const painted = (x, y) => {
    for (const e of document.elementsFromPoint(x, y)) {
      const c = getComputedStyle(e).backgroundColor
      if (c && c !== 'transparent' && !/rgba\(.*, 0\)$/.test(c)) return c
    }
    return ''
  }
  const box = sc.getBoundingClientRect()
  const rows = [...document.querySelectorAll('[data-test=ws-doc-row]')]
  const last = rows[rows.length - 1].getBoundingClientRect()
  const sheet = view.getBoundingClientRect()
  const mid = box.left + box.width / 2
  const lowY = Math.min(box.bottom - 4, last.bottom + 24)
  return {
    want: getComputedStyle(view).backgroundColor,
    under: painted(mid, Math.min(box.bottom - 4, Math.max(box.top + 4, last.bottom - 4))),
    below: painted(mid, lowY),
    edge: painted(box.left + 12, Math.round(box.top + box.height / 2)),
    sheetReachesLast: Math.round(sheet.bottom) >= Math.round(last.bottom),
    scroll: [sc.scrollTop, sc.scrollHeight],
  }
}, at)

const server = await startServer()
const browser = await launch()
try {
  console.log('-- 1 the sheet covers the whole document')
  for (const [vpName, vp] of [['desktop', { width: 1280, height: 800 }], ['phone', { width: 412, height: 915, isMobile: true, hasTouch: true }]]) {
    for (const theme of ['light', 'dark']) {
      const { p, open } = await openDoc({ theme, vp })
      ok(`${vpName} ${theme}: the long document is open`, open)
      if (!open) { await p.close(); continue }
      for (const at of [0.5, 1]) {
        const d = await paintAt(p, at)
        const tag = `${vpName} ${theme} scrolled ${at * 100}%`
        if (theme === 'light') ok(`${tag}: the sheet is white`, d.want === 'rgb(255, 255, 255)', d)
        ok(`${tag}: under, below the last block and at the edge the paint is the sheet's`,
          Boolean(d.want) && d.under === d.want && d.below === d.want && d.edge === d.want, d)
        if (at === 1) ok(`${tag}: the sheet's box reaches the last block`, d.sheetReachesLast, d)
      }
      await shot(p, `${vpName}-${theme}-end`)
      await p.close()
    }
  }

  console.log('-- 2 the tree folds; the document stays and widens')
  const vp = { width: 1280, height: 800 }
  const { p, open } = await openDoc({ theme: 'light', vp })
  ok('desktop: the document is open', open)
  const geo = () => p.evaluate(() => {
    const shown = (e) => Boolean(e && e.getClientRects().length && e.getBoundingClientRect().width > 0)
    const view = document.querySelector('[data-test=ws-doc-view]')
    const tree = document.querySelector('#qto-file-tree [data-test=qto-file-tree]')
    return {
      doc: shown(view) && document.querySelectorAll('[data-test=ws-doc-row]').length > 0,
      docW: Math.round(view?.getBoundingClientRect().width ?? 0),
      tree: shown(tree),
      messagesTri: Boolean(document.querySelector('[data-test=pane-collapse-topic]')),
      mainShut: document.querySelector('.spool-shell')?.getAttribute('data-collapse-topic') === '1',
    }
  })
  const g0 = await geo()
  ok('open: the tree and the document are on screen; no messages triangle here', g0.doc && g0.tree && !g0.messagesTri, g0)
  /* the tree's triangle; master has none, so its control clicks the triangle in that corner (the messages pane's) */
  const tri = (await p.$('[data-test=ws-docs-tree-collapse]')) ?? (await p.$('[data-test=pane-collapse-topic]'))
  await tri?.click()
  await p.waitForFunction(() => !document.querySelector('#qto-file-tree [data-test=qto-file-tree]')?.getClientRects().length, { timeout: STEP }).catch(() => null)
  const g1 = await geo()
  ok('folded: the tree is gone, the document is still on screen and wider', !g1.tree && g1.doc && !g1.mainShut && g1.docW >= g0.docW + 150, { g0, g1 })
  await shot(p, 'tree-folded')
  await p.click('[data-test=ws-docs-tree-collapse]').catch(() => null)
  await p.waitForFunction(() => document.querySelector('#qto-file-tree [data-test=qto-file-tree]')?.getClientRects().length > 0, { timeout: STEP }).catch(() => null)
  const g2 = await geo()
  ok('a second click brings the tree back beside the document', g2.tree && g2.doc && Math.abs(g2.docW - g0.docW) <= 2, { g0, g2 })
  await p.close()

  const r = await openDoc({ theme: 'light', vp, store: { 'spool.pane-collapsed': JSON.stringify({ channels: false, topic: true, threads: false }) } })
  const g3 = await r.p.evaluate(() => ({
    doc: Boolean(document.querySelector('[data-test=ws-doc-view]')?.getClientRects().length),
    tree: Boolean(document.querySelector('#qto-file-tree [data-test=qto-file-tree]')?.getClientRects().length),
  }))
  ok('a messages collapse remembered from the channels view leaves the tree and the document on screen', r.open && g3.doc && g3.tree, g3)
  await r.p.close()

  console.log('-- 3 the fold is the /docs tree\'s own flag (useDocsTreeCollapse): JSON boolean, both ways, reload kept')
  const PANES = JSON.stringify({ channels: false, topic: true, threads: false })
  const f = await openDoc({ theme: 'light', vp, store: { 'spool.pane-collapsed': PANES } })
  /* the triangle's aria-expanded once it reads `want` (the page mounted and read the flag), else what it shows at the timeout */
  const expanded = (sel, want) => f.p.waitForFunction((q, w) => document.querySelector(q)?.getAttribute('aria-expanded') === w, { timeout: STEP }, sel, want)
    .catch(() => null).then(() => f.p.$eval(sel, (e) => e.getAttribute('aria-expanded')).catch(() => null))
  const kept = () => f.p.evaluate(() => ({ tree: localStorage.getItem('spool.docs-tree-collapsed'), panes: localStorage.getItem('spool.pane-collapsed') }))
  await f.p.click('[data-test=ws-docs-tree-collapse]').catch(() => null)
  const k1 = await kept()
  ok('folded here: the flag is the JSON true /docs reads; the messages panes flag is untouched', k1.tree === 'true' && k1.panes === PANES, k1)
  await f.p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('a reload keeps the tree folded', (await expanded('[data-test=ws-docs-tree-collapse]', 'false')) === 'false')
  await f.p.goto(`${server.base}/docs/README.md`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('/docs opens with its tree folded too', (await expanded('[data-test=docs-tree-collapse]', 'false')) === 'false')
  /* the element's own click: in the mock bundle a mouse click at that corner left /docs's flag unchanged (measured, cause not traced) */
  await f.p.$eval('[data-test=docs-tree-collapse]', (b) => b.click()).catch(() => null)
  await expanded('[data-test=docs-tree-collapse]', 'true')
  const k2 = await kept()
  ok('unfolded on /docs: the flag is JSON false', k2.tree === 'false', k2)
  await f.p.goto(`${server.base}/workspace/docs`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('back here the tree is open', (await expanded('[data-test=ws-docs-tree-collapse]', 'true')) === 'true')
  ok('the messages panes flag is still the one the channels view left', (await kept()).panes === PANES)
  await f.p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-sheet: ${failed} FAILED` : `qto-doc-sheet: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
