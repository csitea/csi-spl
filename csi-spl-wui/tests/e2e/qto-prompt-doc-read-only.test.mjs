// SPL-8920 (owner HUM-10, forms c47b0aa8 "Who may change the prompt texts in
// Qto? Only the admins" and 89e427db B; spec 200 section 6.3): a document in
// the Qto folder /prompts/sys is written by the workspace's admins only. The
// hub's head says read_only to any other reader, and the editor shows it read
// only. On the mock tenant (its -doctree-mock.ts plays the hub's guard; the
// reader is no admin while sessionStorage['wsdoc-mock-not-admin'] is '1'):
// - a non-admin opening /prompts/sys/<doc>: the read-only notice shows, the
//   title is not editable, the section's heading and text are read only, the
//   section menu offers only its view entries (no delete, no add), and a
//   write the page could still send is refused 403 prompt_docs_admin_only;
// - the same non-admin on a document outside /prompts/sys: no notice, the
//   title is editable, the menu offers delete (the guard is that folder only);
// - the notice in its longest locale (el) fits a 360 and a 412 px phone;
// - an admin on the prompt doc: no notice, editable, the menu offers delete.
// Control (commit body): with WorkspaceDocsPage not passing read-only to the
// view, the notice, title and menu checks of the non-admin FAIL.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-prompt-doc-read-only.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const NOT_ADMIN = 'wsdoc-mock-not-admin'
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

/** a navigation that must succeed: a failed one stops the test (no later step runs on a broken page) */
async function nav(p, url) {
  const resp = await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!resp || !resp.ok()) throw new Error(`navigation to ${url} failed: ${resp ? resp.status() : 'no response'}`)
}

/** /prompts/sys/<prompt doc> and an open doc at the top, each with one section */
async function seed(p) {
  await nav(p, server.base + '/workspace/docs')
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const prompts = (await hub(p, 'POST', '/folders', { name: 'prompts' })).id
  const sys = (await hub(p, 'POST', '/folders', { name: 'sys', parent: prompts })).id
  const made = {}
  for (const [k, title, parent] of [['prompt', 'E2E truth rule', sys], ['open', 'E2E open notes', '']]) {
    const d = await hub(p, 'POST', '', { title, parent })
    const h = await hub(p, 'GET', '/' + d.id)
    await hub(p, 'POST', `/${d.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'Prompt', body: 'Speak the truth.' })
    made[k] = d.id
  }
  return made
}

async function asAdmin(p, admin) {
  await p.evaluate((k, on) => (on ? sessionStorage.removeItem(k) : sessionStorage.setItem(k, '1')), NOT_ADMIN, admin)
}

async function openDoc(p, id) {
  await nav(p, `${server.base}/workspace/docs?doc=${id}&view=doc`)
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP })
}

/** what the open document offers: the notice, the title's editability, the section heading, the menu's entries */
async function state(p) {
  const s = await p.evaluate(() => ({
    notice: Boolean(document.querySelector('[data-test=ws-doc-read-only]')),
    titleEditable: document.querySelector('[data-test=ws-doc-doctitle]')?.getAttribute('contenteditable'),
    headingReadOnly: document.querySelector('[data-test=ws-doc-title]')?.readOnly === true,
  }))
  await p.click('[data-test=ws-doc-menu-btn]')
  await p.waitForSelector('[data-testid=ws-doc-menu-copy_link]', { visible: true, timeout: STEP })
  s.menu = await p.$$eval('[data-testid^=ws-doc-menu-]', (els) => els.map((e) => e.getAttribute('data-testid').replace('ws-doc-menu-', '')))
  await p.keyboard.press('Escape')
  await p.waitForSelector('[data-testid=ws-doc-menu-copy_link]', { hidden: true, timeout: STEP })
  return s
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  p.on('pageerror', (e) => ok('no page error', false, { error: String(e) }))
  const made = await seed(p)

  await asAdmin(p, false)
  await openDoc(p, made.prompt)
  const ro = await state(p)
  ok('a non-admin on /prompts/sys: the read-only notice shows', ro.notice, ro)
  ok('... the title is not editable', ro.titleEditable === 'false', ro)
  ok('... the section heading is read only', ro.headingReadOnly, ro)
  ok('... the menu offers only its view entries', !ro.menu.includes('delete') && !ro.menu.includes('add_child') && ro.menu.includes('export_md'), ro.menu)
  const h = await hub(p, 'GET', '/' + made.prompt)
  ok('... the head says read_only', h.read_only === true, h)
  const w = await p.evaluate((id) => window.__wsDocTreeCall('PATCH', '/' + id, { title: 'lie' }).then((r) => ({ r }), (e) => ({ e: String(e?.message ?? e) })), made.prompt)
  const after = await hub(p, 'GET', '/' + made.prompt)
  ok('... a rename is refused and changes nothing', after.title === 'E2E truth rule', { w, title: after.title })

  await openDoc(p, made.open)
  const open = await state(p)
  ok('the same non-admin on a doc outside /prompts/sys: no notice, editable, delete offered',
    !open.notice && open.titleEditable === 'plaintext-only' && !open.headingReadOnly && open.menu.includes('delete'), open)

  /* locale-fit-at-360: the longest translation of the notice (el, 106 characters) on a phone */
  for (const width of [360, 412]) {
    await p.setViewport({ width, height: 800 })
    await nav(p, `${server.base}/el/workspace/docs?doc=${made.prompt}&view=doc`)
    await p.waitForSelector('[data-test=ws-doc-read-only]', { visible: true, timeout: STEP })
    const fit = await p.evaluate(() => {
      const n = document.querySelector('[data-test=ws-doc-read-only]')
      const r = n.getBoundingClientRect()
      return { text: n.textContent.trim(), left: r.left, right: r.right, vw: window.innerWidth, scroll: document.documentElement.scrollWidth, clip: n.scrollWidth > n.clientWidth }
    })
    ok(`el at ${width} px: the notice is in Greek, inside the viewport, no horizontal scroll`,
      fit.text.includes('διαχειριστής') && fit.left >= 0 && fit.right <= fit.vw && fit.scroll <= fit.vw && !fit.clip, fit)
  }
  await p.setViewport({ width: 1280, height: 800 })

  await asAdmin(p, true)
  await openDoc(p, made.prompt)
  const adm = await state(p)
  ok('an admin on /prompts/sys: no notice, editable, delete offered',
    !adm.notice && adm.titleEditable === 'plaintext-only' && !adm.headingReadOnly && adm.menu.includes('delete'), adm)
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-prompt-doc-read-only: ${failed} FAILED` : `qto-prompt-doc-read-only: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
