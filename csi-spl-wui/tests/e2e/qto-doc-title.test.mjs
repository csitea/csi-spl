// SPL-7215 (owner HUM-10, t1 msg 22755cde: "the qto documents titles are not
// set and cannot be saved"; csitea topic 1dbb475c: every doc, the tree has
// the name, the editor's title reads "Untitled document"). The hub's list
// (GET /v1/workspace/doctree) is the 200 most recently changed documents
// (docTreeListMax); prd's csitea workspace holds 411. The doc view took its
// title from that list, so an older document read "Untitled document", and
// a focus and blur of the title (no typing) renamed it to that text: prd's
// rev log has two such renames on 2026-12-03 18:29Z.
//
// On a synthetic older document (made first, then 200 newer ones, so the
// mock's list, capped as the hub's, leaves it out):
// - the title field shows its stored title;
// - a focus and blur with no typing renames nothing (the hub's head keeps it);
// - a typed title saved with Enter is the hub's title, and still there after
//   a reload after 200 newer documents (the rename made it the newest, so
//   they push it out of the list again, as a busy workspace does).
// Control: on master 2d6bd1b2a (with this commit's mock cap) the field reads
// "Untitled document", the blur renames the doc to it, and the reload reads
// "Untitled document" again: those three checks FAIL.
//
//   node tests/e2e/qto-doc-title.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-title.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const NEWER = 200 /* the hub's docTreeListMax */
const OLD = 'E2E older doc title'
const NEW = 'E2E renamed doc title'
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
const headTitle = async (p, id) => (await hub(p, 'GET', '/' + id)).title
const shown = (p) => p.$eval('[data-test=ws-doc-doctitle]', (e) => e.textContent.trim()).catch(() => '')

/** the older document, then NEWER ones after the clock has moved on: the list leaves the first out */
const newer = (p, tag) => p.evaluate(async (n, tag) => {
  for (let i = 1; i <= n; i++) await window.__wsDocTreeCall('POST', '', { title: `E2E newer ${tag} ${i}` })
}, NEWER, tag)

async function seed(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const made = await hub(p, 'POST', '', { title: OLD })
  const h = await hub(p, 'GET', '/' + made.id)
  /* one section: an empty document shows its "add the first item" state, not the title */
  await hub(p, 'POST', `/${made.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'E2E section', body: 'Synthetic text.' })
  const at = (await hub(p, 'GET', '/' + made.id)).updated_at
  await p.waitForFunction((t) => new Date().toISOString() > t, { timeout: STEP }, at)
  await newer(p, 'a')
  return made.id
}

async function openDoc(p, id) {
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-doc-doctitle]', { visible: true, timeout: STEP }).catch(() => null)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const id = await seed(p)
  const listed = (await hub(p, 'GET', '')).docs.map((d) => d.id)
  ok(`precondition: the list holds ${NEWER} documents and not the older one`, listed.length === NEWER && !listed.includes(id), { n: listed.length })

  await openDoc(p, id)
  await p.waitForFunction((want) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent.trim() === want, { timeout: STEP }, OLD).catch(() => null)
  ok('the title field shows the older document\'s stored title', await shown(p) === OLD, { shown: await shown(p) })

  /* focus and blur, no typing: no rename */
  await p.click('[data-test=ws-doc-doctitle]')
  await p.$eval('[data-test=ws-doc-doctitle]', (e) => e.blur())
  await p.waitForNetworkIdle({ idleTime: 300, timeout: STEP }).catch(() => null)
  ok('a focus and blur with no typing keeps the stored title', await headTitle(p, id) === OLD, { hub: await headTitle(p, id) })

  /* type a new title, Enter */
  await p.click('[data-test=ws-doc-doctitle]')
  await p.keyboard.down('Control')
  await p.keyboard.press('KeyA')
  await p.keyboard.up('Control')
  await p.keyboard.type(NEW)
  await p.keyboard.press('Enter')
  await p.waitForFunction(async (id, want) => (await window.__wsDocTreeCall('GET', '/' + id)).title === want, { timeout: STEP }, id, NEW).catch(() => null)
  ok('a typed title saved with Enter is the hub\'s title', await headTitle(p, id) === NEW, { hub: await headTitle(p, id), shown: await shown(p) })

  const at = (await hub(p, 'GET', '/' + id)).updated_at
  await p.waitForFunction((t) => new Date().toISOString() > t, { timeout: STEP }, at)
  await newer(p, 'b')
  const relisted = (await hub(p, 'GET', '')).docs.map((d) => d.id)
  ok('precondition: 200 newer documents push the renamed one out of the list again', !relisted.includes(id), { n: relisted.length })
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction((want) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent.trim() === want, { timeout: STEP }, NEW).catch(() => null)
  ok('after a reload the title field shows the saved title', await shown(p) === NEW, { shown: await shown(p) })
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-title: ${failed} FAILED` : `qto-doc-title: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
