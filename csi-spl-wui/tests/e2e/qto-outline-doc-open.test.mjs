// SPL-7277 (owner HUM-10, csitea topic 9123e196, poll 86b01e84 answer A): in
// /workspace/docs a click on the explorer tree row of an OUTLINE document (its
// items are heading links only: attrs.target on each, attrs.numbered=false,
// no bodies), or on one of its heading rows, changed the URL to that document
// but kept the previously open document's body under "Untitled document".
//
// On synthetic documents (a document with a body, then an outline document of
// heading links), each opened from the tree after the other:
// - a click on the outline document's row shows its title and its headings,
//   never the previous document's body;
// - a click on one of its heading rows from another document does the same,
//   the URL naming the document and the heading;
// - a click on a heading row of the open document keeps it and moves the hash;
// - a ?doc= the router alone changes (a popstate, as Back / Forward does) shows
//   that document: the page opened only from its own calls, so this kept the
//   previous body under "Untitled document", the owner's screen.
//
//   node tests/e2e/qto-outline-doc-open.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-outline-doc-open.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const HEADINGS = 40
const BODY = 'E2E body text of the first document.'
const FIRST = 'E2E body document'
const OUTLINE = 'E2E outline document'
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

/** what the page shows: the title field, the first document's body on screen or not, the heading count, the URL */
const screen = (p) => p.evaluate((body) => ({
  title: document.querySelector('[data-test=ws-doc-doctitle]')?.textContent.trim() ?? '',
  oldBody: document.querySelector('[data-test=ws-doc-view]')?.innerHTML.includes(body) ?? false,
  headings: document.querySelectorAll('[data-test=ws-doc-title]').length,
  url: location.search + location.hash,
}), BODY)

/** the document on screen is `title` with `n` headings, and the first document's body is gone */
const shows = (p, title, n) => p.waitForFunction((title, n, body) =>
  document.querySelector('[data-test=ws-doc-doctitle]')?.textContent.trim() === title
  && document.querySelectorAll('[data-test=ws-doc-title]').length === n
  && !document.querySelector('[data-test=ws-doc-view]')?.innerHTML.includes(body),
{ timeout: STEP }, title, n, BODY).then(() => true, () => false)

/** a document with a body, then the outline one: heading links only, unnumbered, no bodies (the SPL-7162 shape) */
async function seed(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  return p.evaluate(async (first, outline, body, n) => {
    const call = window.__wsDocTreeCall
    const a = await call('POST', '', { title: first })
    let h = await call('GET', '/' + a.id)
    await call('POST', `/${a.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'E2E section', body })
    const o = await call('POST', '', { title: outline })
    const items = []
    for (let i = 1; i <= n; i++) {
      h = await call('GET', '/' + o.id)
      const r = await call('POST', `/${o.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: i, title: `E2E heading ${i}`, body: '' })
      const sub = await call('GET', `/${o.id}/subtree`)
      const it = sub.items.find((x) => x.id === r.item)
      await call('PATCH', `/${o.id}/items/${r.item}`, { rev: it.rev, field: 'attrs', value: JSON.stringify({ target: `https://example.com/e2e/${i}`, numbered: false }) })
      items.push(r.item)
    }
    return { first: a.id, outline: o.id, items }
  }, FIRST, OUTLINE, BODY, HEADINGS)
}

async function clickRow(p, key) {
  const sel = `#qto-file-tree [data-key="${key}"]`
  await p.waitForSelector(sel, { visible: true, timeout: STEP })
  const at = await p.$eval(sel, (e) => { e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return { x: r.left + 60, y: r.top + r.height / 2 } })
  await p.mouse.click(at.x, at.y)
}

/** the tree row key of one heading of a document, '' when it is not drawn */
const headingKey = (p, doc, item) => p.$$eval('#qto-file-tree [data-key]', (rows, doc, item) =>
  rows.map((r) => r.getAttribute('data-key') || '').find((k) => k.includes(doc) && k.endsWith(item)) || '', doc, item)

async function openFirst(p, ids) {
  await p.goto(`${server.base}/workspace/docs?doc=${ids.first}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction((body) => document.querySelector('[data-test=ws-doc-view]')?.innerHTML.includes(body), { timeout: STEP }, BODY).catch(() => null)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const ids = await seed(p)
  const sub = await hub(p, 'GET', `/${ids.outline}/subtree`)
  ok('precondition: the outline document holds only unnumbered heading links with no bodies',
    sub.items.filter((it) => it.parent).every((it) => !it.body && it.attrs?.numbered === false && it.attrs?.target), { n: sub.items.length - 1 })

  /* 1. the outline document's row, after the first document */
  await openFirst(p, ids)
  ok('precondition: the first document shows its body', (await screen(p)).oldBody, await screen(p))
  await clickRow(p, 'd:' + ids.outline)
  ok('a click on the outline document\'s row shows its title and headings, not the previous body', await shows(p, OUTLINE, HEADINGS), await screen(p))

  /* 2. one of its heading rows, from the first document opened by its tree row (no reload: the outline row expanded in step 1 stays open) */
  await clickRow(p, 'd:' + ids.first)
  ok('precondition: the first document\'s row opens it with its body', await p.waitForFunction((body) => document.querySelector('[data-test=ws-doc-view]')?.innerHTML.includes(body), { timeout: STEP }, BODY).then(() => true, () => false), await screen(p))
  const tgt = ids.items[HEADINGS - 3]
  await p.waitForFunction((doc, item) => [...document.querySelectorAll('#qto-file-tree [data-key]')].some((r) => (r.getAttribute('data-key') || '').includes(doc) && r.getAttribute('data-key').endsWith(item)), { timeout: STEP }, ids.outline, tgt).catch(() => null)
  const key = await headingKey(p, ids.outline, tgt)
  ok('precondition: the tree draws the outline document\'s heading rows', Boolean(key), { key })
  if (key) await clickRow(p, key)
  ok('a click on an outline heading row from another document shows the outline document', await shows(p, OUTLINE, HEADINGS), await screen(p))
  ok('... and the URL names it and the heading', await p.waitForFunction((doc, item) => location.search.includes(doc) && location.hash === '#ws-doc-' + item, { timeout: STEP }, ids.outline, tgt).then(() => true, () => false), await screen(p))

  /* 3. a heading row of the open document: the document stays, the hash moves */
  if (key) await clickRow(p, key.replace(tgt, ids.items[1]))
  const moved = await p.waitForFunction((item) => location.hash === '#ws-doc-' + item, { timeout: STEP }, ids.items[1]).then(() => true, () => false)
  ok('a heading row of the open document keeps it and moves the hash', moved && await shows(p, OUTLINE, HEADINGS), await screen(p))

  /* 4. the router alone moves ?doc= (a popstate, as Back / Forward does; no tree click, no open() call):
     the page shows the document the URL names, never the previous one under "Untitled document" */
  await p.evaluate((doc) => {
    history.pushState(history.state, '', `${location.pathname}?doc=${doc}&view=doc`)
    window.dispatchEvent(new PopStateEvent('popstate', { state: history.state }))
  }, ids.first)
  const back = await p.waitForFunction((title, body) =>
    document.querySelector('[data-test=ws-doc-doctitle]')?.textContent.trim() === title
    && document.querySelector('[data-test=ws-doc-view]')?.innerHTML.includes(body), { timeout: STEP }, FIRST, BODY).then(() => true, () => false)
  ok('a router-only ?doc= change shows that document\'s title and body', back, await screen(p))
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-outline-doc-open: ${failed} FAILED` : `qto-outline-doc-open: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
