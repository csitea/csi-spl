// SPL-7286 (c-996 msg b3f3f0ef, split out of SPL-7277). The hub's list
// (GET /v1/workspace/doctree) is the 200 most recently changed documents, so
// the Qto tree draws an older document from its folder node (headOf), and
// that head had root '': its subtree hung from nothing, so the tree drew no
// heading rows for it and its row lost its chevron once read.
//
// On a synthetic older document with headings (made first, then 200 newer
// ones, so the mock's list, capped as the hub's, leaves it out):
// - desktop 1280x800: its row expands and shows its heading rows, and a
//   heading with a sub-heading expands to it;
// - phone 390x844: a tap on its row drills into its headings (not open).
// Control: on master 81ffc9aba4 the expanded row draws no heading row, and
// the phone tap opens the document instead of drilling.
//
//   node tests/e2e/qto-tree-headings-capped.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-tree-headings-capped.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const NEWER = 200 /* the hub's docTreeListMax */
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

const hub = (p, m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)
/* the desktop's tree, else (phone) the page's drill list: a phone keeps the layout's tree in the DOM, hidden */
let tree = '#qto-file-tree [data-test=qto-file-tree]'
const rowSel = (key) => `${tree} [data-key="${key}"]`
const seen = (p, key) => p.waitForSelector(rowSel(key), { visible: true, timeout: STEP }).then(() => true, () => false)
const keys = (p, doc) => p.$$eval(`${tree} [data-key^="i:${doc}:"]`, (els) => els.map((e) => e.dataset.key)).catch(() => [])

/** an older document: two headings, the first with a sub-heading, then NEWER documents after it */
async function seed(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const made = await hub(p, 'POST', '', { title: 'E2E capped headings doc' })
  let h = await hub(p, 'GET', '/' + made.id)
  const add = async (anchor, ord, title) => {
    const r = await hub(p, 'POST', `/${made.id}/items`, { rev: h.rev, anchor, where: 'child', ord, title, body: 'Synthetic text.' })
    h = { ...h, rev: r.rev }
    return r.item
  }
  const a = await add(h.root, 0, 'E2E heading A')
  const b = await add(h.root, 1, 'E2E heading B')
  const a1 = await add(a, 0, 'E2E heading A1')
  const at = (await hub(p, 'GET', '/' + made.id)).updated_at
  await p.waitForFunction((t) => new Date().toISOString() > t, { timeout: STEP }, at)
  await p.evaluate(async (n) => {
    for (let i = 1; i <= n; i++) await window.__wsDocTreeCall('POST', '', { title: `E2E newer ${i}` })
  }, NEWER)
  const out = !(await hub(p, 'GET', '')).docs.some((d) => d.id === made.id)
  return { id: made.id, a, b, a1, out }
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const s = await seed(p)
  ok(`precondition: ${NEWER} newer documents leave the older one out of the list`, s.out)

  /* desktop: the row expands to its heading rows */
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('precondition: its tree row is on screen', await seen(p, `d:${s.id}`))
  await p.$eval(`${rowSel(`d:${s.id}`)} [data-test=file-tree-toggle]`, (e) => { e.scrollIntoView({ block: 'center' }); e.click() }).catch(() => {})
  const both = await seen(p, `i:${s.id}:${s.a}`) && await seen(p, `i:${s.id}:${s.b}`)
  ok('expanded, the row shows its heading rows', both, { rows: await keys(p, s.id) })
  ok('... and keeps its chevron', Boolean(await p.$(`${rowSel(`d:${s.id}`)} [data-test=file-tree-toggle]`)))
  await p.$eval(`${rowSel(`i:${s.id}:${s.a}`)} [data-test=file-tree-toggle]`, (e) => e.click()).catch(() => {})
  ok('a heading with a sub-heading expands to it', await seen(p, `i:${s.id}:${s.a1}`), { rows: await keys(p, s.id) })

  /* phone: a tap drills into its headings */
  tree = '[data-test=qto-file-tree]:not(#qto-file-tree *)'
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('phone precondition: its row is on screen', await seen(p, `d:${s.id}`))
  await p.$eval(rowSel(`d:${s.id}`), (e) => { e.scrollIntoView({ block: 'center' }); e.click() }).catch(() => {})
  const drilled = await p.waitForFunction((d) => new URL(location.href).searchParams.get('in') === `d:${d}`, { timeout: STEP }, s.id).then(() => true, () => false)
  ok('phone: a tap on its row drills into it', drilled, { url: p.url() })
  ok('phone: the drill level shows its headings', drilled && await seen(p, `i:${s.id}:${s.a}`) && await seen(p, `i:${s.id}:${s.b}`), { rows: await keys(p, s.id) })
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-tree-headings-capped: ${failed} FAILED` : `qto-tree-headings-capped: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
