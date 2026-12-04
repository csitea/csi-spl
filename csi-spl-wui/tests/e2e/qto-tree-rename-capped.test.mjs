// SPL-7249 (after SPL-7215; owner HUM-10, t1 msg 22755cde: "the qto
// documents titles are not set and cannot be saved"). The hub's list
// (GET /v1/workspace/doctree) is the 200 most recently changed documents
// (docTreeListMax). The tree's Rename and Delete dialogs read the document's
// name from that list, so for an older document Rename opened empty (and its
// confirm renamed the document to the default title) and Delete named it
// "Untitled document".
//
// On a synthetic older document (made first, then 200 newer ones, so the
// mock's list, capped as the hub's, leaves it out):
// - the tree's Rename opens with its stored title, and confirming it
//   unchanged sends no PATCH (the hub's rev stays);
// - a typed name is the hub's title and the row's, still there after a reload;
// - pushed out of the list again, the tree's Delete names it, and deletes it.
// Control: on master b1b174adb the Rename field is empty, its unchanged
// confirm renames the document, and Delete reads "Untitled document".
//
//   node tests/e2e/qto-tree-rename-capped.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-tree-rename-capped.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const NEWER = 200 /* the hub's docTreeListMax */
const OLD = 'E2E capped tree doc'
const NEW = 'E2E capped tree renamed'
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
const rowSel = (id) => `#qto-file-tree [data-key="d:${id}"]`
const row = (p, id) => p.$eval(rowSel(id), (e) => e.textContent.trim()).catch(() => '')
const rowIs = (p, id, want) => p.waitForFunction((sel, want) => document.querySelector(sel)?.textContent.trim() === want, { timeout: STEP }, rowSel(id), want).then(() => true, () => false)
const titleIs = (p, id, want) => p.waitForFunction(async (id, want) => (await window.__wsDocTreeCall('GET', '/' + id)).title === want, { timeout: STEP }, id, want).then(() => true, () => false)
const renameField = (p) => p.waitForSelector('[data-test=qto-rename-title]', { visible: true, timeout: STEP }).catch(() => null)

/** NEWER documents after the clock has moved past doc's last change: true when the list leaves doc out */
async function pushOut(p, id, tag) {
  const at = (await hub(p, 'GET', '/' + id)).updated_at
  await p.waitForFunction((t) => new Date().toISOString() > t, { timeout: STEP }, at)
  await p.evaluate(async (n, tag) => {
    for (let i = 1; i <= n; i++) await window.__wsDocTreeCall('POST', '', { title: `E2E newer ${tag} ${i}` })
  }, NEWER, tag)
  return !(await hub(p, 'GET', '')).docs.some((d) => d.id === id)
}

async function seed(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const made = await hub(p, 'POST', '', { title: OLD })
  const h = await hub(p, 'GET', '/' + made.id)
  await hub(p, 'POST', `/${made.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'E2E section', body: 'Synthetic text.' })
  return made.id
}

/** the document open: its tree row is on screen */
async function openDoc(p, id) {
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(rowSel(id), { visible: true, timeout: STEP }).catch(() => null)
}

/** the tree row's context menu, then its entry */
async function treeMenu(p, id, entry) {
  const at = await p.$eval(rowSel(id), (e) => { e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return { x: r.left + 40, y: r.top + r.height / 2 } }).catch(() => null)
  if (at) await p.mouse.click(at.x, at.y, { button: 'right' })
  await p.waitForSelector(`[data-testid=qto-doc-menu-${entry}]`, { visible: true, timeout: STEP }).then((b) => b.click(), () => null)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const id = await seed(p)
  ok(`precondition: ${NEWER} newer documents leave the older one out of the list`, await pushOut(p, id, 'a'))
  await openDoc(p, id)
  ok('precondition: its tree row shows its stored title', await rowIs(p, id, OLD), { row: await row(p, id) })

  /* Rename: the stored title, and an unchanged confirm sends nothing */
  const rev0 = (await hub(p, 'GET', '/' + id)).rev
  await treeMenu(p, id, 'rename')
  let input = await renameField(p)
  const value = input ? await input.evaluate((e) => e.value) : null
  ok('the tree\'s Rename opens with the document\'s stored title', value === OLD, { value })
  if (input) await p.click('[data-test=qto-rename-save]')
  await p.waitForFunction(() => !document.querySelector('[data-test=qto-rename-title]'), { timeout: STEP }).catch(() => null)
  const h1 = await hub(p, 'GET', '/' + id)
  ok('confirming the name unchanged renames nothing (no PATCH: same rev, same title)', h1.rev === rev0 && h1.title === OLD, { rev0, rev: h1.rev, title: h1.title })

  /* Rename to a typed name: the hub's, the row's, and after a reload */
  await treeMenu(p, id, 'rename')
  input = await renameField(p)
  if (input) {
    await input.click({ count: 3 })
    await p.keyboard.type(NEW)
    await p.click('[data-test=qto-rename-save]')
  }
  ok('a typed name is the hub\'s title', await titleIs(p, id, NEW), { hub: (await hub(p, 'GET', '/' + id)).title })
  ok('... its row shows it', await rowIs(p, id, NEW), { row: await row(p, id) })
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('... still there after a reload', await rowIs(p, id, NEW), { row: await row(p, id) })

  /* Delete, pushed out of the list again: it names the document, and deletes it */
  ok('precondition: 200 newer documents push the renamed one out of the list again', await pushOut(p, id, 'b'))
  await openDoc(p, id)
  await treeMenu(p, id, 'delete')
  const body = await p.waitForSelector('[data-testid=qto-delete-body]', { visible: true, timeout: STEP }).then((el) => el.evaluate((e) => e.textContent.trim()), () => '')
  ok('the tree\'s Delete names the document', body.includes(NEW), { body })
  await p.click('[data-testid=qto-delete-confirm]').catch(() => {})
  const gone = await p.waitForFunction((id) => window.__wsDocTreeCall('GET', '/' + id).then(() => false, () => true), { timeout: STEP }, id).then(() => true, () => false)
  ok('... and confirming deletes that document', gone)
  ok('... its row is gone', await p.waitForFunction((sel) => !document.querySelector(sel), { timeout: STEP }, rowSel(id)).then(() => true, () => false))
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-tree-rename-capped: ${failed} FAILED` : `qto-tree-rename-capped: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
