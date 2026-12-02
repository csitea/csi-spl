// SPL-7071 Part 2: in-app navigation to /workspace/docs?doc=<id>&view=doc
// and /workspace/docs?doc=<id>&view=doc#ws-doc-<item> while already on
// /workspace/docs opens that exact doc in the right pane, expands its nested
// folders and scrolls the selected tree row into view, and scrolls the linked
// subsection heading to the top below the sticky header.
//
//   node tests/e2e/qto-link-opens-doc.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-link-opens-doc.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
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

const nav = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)

function readLanding(p, doc, f1, f2, item) {
  return p.evaluate((doc, f1, f2, item) => {
    const tree = document.querySelector('#qto-file-tree')
    const tr = tree?.getBoundingClientRect()
    const row = document.querySelector(`#qto-file-tree [data-key="d:${doc}"]`)
    const rr = row?.getBoundingClientRect()
    const sel = document.querySelector('#qto-file-tree [aria-selected=true]')?.getAttribute('data-key') ?? ''
    const f1Open = f1 ? document.querySelector(`#qto-file-tree [data-key="f:${f1}"]`)?.getAttribute('aria-expanded') : null
    const f2Open = f2 ? document.querySelector(`#qto-file-tree [data-key="f:${f2}"]`)?.getAttribute('aria-expanded') : null
    const h = item ? document.getElementById('ws-doc-' + item) : null
    const tools = document.querySelector('[data-test=ws-doc-bar]')
    const bar = tools?.closest('.feed-header') ?? tools
    return {
      title: document.querySelector('[data-test=ws-doc-doctitle]')?.textContent?.trim() ?? '',
      sel,
      f1Open,
      f2Open,
      inTreeView: Boolean(tr && rr && rr.top >= tr.top - 1 && rr.bottom <= tr.bottom + 1),
      treeScrollTop: tree?.scrollTop ?? 0,
      gap: h && bar ? Math.round((h.getBoundingClientRect().top - bar.getBoundingClientRect().bottom) * 10) / 10 : null,
      scroll: document.querySelector('.wsdocs-page .feed-body')?.scrollTop ?? -1,
      hash: decodeURIComponent(location.hash),
      status: document.querySelector('[data-test=ws-doc-status]')?.textContent?.trim() ?? '',
    }
  }, doc, f1, f2, item)
}

async function seedFixture(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const data = await p.evaluate(async () => {
    const call = window.__wsDocTreeCall
    const fillDoc = async (doc, rev, root, count) => {
      const ids = []
      for (let i = 1; i <= count; i++) {
        const r = await call('POST', `/${doc}/items`, {
          rev, anchor: root, where: 'child', ord: i,
          title: `Part ${i}`, body: `Paragraph ${i}. `.repeat(30),
        })
        rev = r.rev
        ids.push(r.item)
      }
      return { rev, ids }
    }
    for (let i = 1; i <= 25; i++) await call('POST', '/folders', { name: `Fold ${String(i).padStart(2, '0')}` })
    const f1 = await call('POST', '/folders', { name: 'Parent Folder' })
    const f2 = await call('POST', '/folders', { parent: f1.id, name: 'Child Folder' })
    const deep = await call('POST', '', { title: 'Nested Deep Doc', parent: f2.id })
    const deepItems = await fillDoc(deep.id, deep.rev, deep.root, 14)
    const sub1 = await call('POST', `/${deep.id}/items`, { rev: deepItems.rev, anchor: deepItems.ids[9], where: 'child', ord: 1, title: 'Sub 10.1', body: 'Sub 10.1 body. '.repeat(25) })
    const sub2 = await call('POST', `/${deep.id}/items`, { rev: sub1.rev, anchor: sub1.item, where: 'child', ord: 1, title: 'Sub 10.1.1', body: 'Sub 10.1.1 body. '.repeat(25) })

    const start = await call('POST', '', { title: 'Start Top Doc' })
    const startItems = await fillDoc(start.id, start.rev, start.root, 12)
    return {
      saved: sessionStorage.getItem('spool.mock.doctree'),
      deep: { doc: deep.id, f1: f1.id, f2: f2.id, sub2: sub2.item },
      start: { doc: start.id, sub: startItems.ids[9] },
    }
  })
  await p.close()
  return data
}

const server = await startServer()
const browser = await launch()
try {
  const fx = await seedFixture(browser, server.base)

  /* 1. Cross-doc in-app navigation from Start Top Doc to Nested Deep Doc + subsection hash */
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  await p.evaluateOnNewDocument((saved) => { try { sessionStorage.setItem('spool.mock.doctree', saved) } catch {} }, fx.saved)
  await p.goto(server.base + `/workspace/docs?doc=${fx.start.doc}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction((t) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent?.trim() === t, { timeout: STEP }, 'Start Top Doc')
  await p.waitForSelector(`#qto-file-tree [data-key="d:${fx.start.doc}"][aria-selected=true]`, { visible: true, timeout: STEP })

  await nav(p, `/workspace/docs?doc=${fx.deep.doc}&view=doc#ws-doc-${fx.deep.sub2}`)
  await p.waitForFunction((t) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent?.trim() === t, { timeout: STEP }, 'Nested Deep Doc').catch(() => null)
  await p.waitForSelector(`#qto-file-tree [data-key="d:${fx.deep.doc}"][aria-selected=true]`, { visible: true, timeout: STEP }).catch(() => null)
  await new Promise((r) => setTimeout(r, 2500))

  const deepGot = await readLanding(p, fx.deep.doc, fx.deep.f1, fx.deep.f2, fx.deep.sub2)
  ok('in-app cross-doc link opens Nested Deep Doc, expands folders, scrolls tree row and subsection to top',
    deepGot.title === 'Nested Deep Doc' && deepGot.sel === `d:${fx.deep.doc}` && deepGot.f1Open === 'true' && deepGot.f2Open === 'true'
      && deepGot.inTreeView && deepGot.treeScrollTop > 0 && deepGot.gap !== null && Math.abs(deepGot.gap) <= 2 && deepGot.scroll > 500
      && deepGot.hash === `#ws-doc-${fx.deep.sub2}` && deepGot.status === '', deepGot)

  /* 2. In-app navigation back to a top-level doc without a hash */
  await nav(p, `/workspace/docs?doc=${fx.start.doc}&view=doc`)
  await p.waitForFunction((t) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent?.trim() === t, { timeout: STEP }, 'Start Top Doc').catch(() => null)
  await p.waitForSelector(`#qto-file-tree [data-key="d:${fx.start.doc}"][aria-selected=true]`, { visible: true, timeout: STEP }).catch(() => null)
  await new Promise((r) => setTimeout(r, 600))

  const backGot = await readLanding(p, fx.start.doc, '', '', '')
  ok('in-app navigation back to top-level doc opens it, selects tree row and scrolls it into view',
    backGot.title === 'Start Top Doc' && backGot.sel === `d:${fx.start.doc}` && backGot.inTreeView && backGot.scroll === 0, backGot)
  await p.close()

  /* 3. From /workspace/docs (no ?doc= query, fallback first doc) to ?doc=<first>&view=doc#ws-doc-<item> */
  const f = await browser.newPage()
  await f.setViewport({ width: 1280, height: 800 })
  await f.evaluateOnNewDocument((saved) => { try { sessionStorage.setItem('spool.mock.doctree', saved) } catch {} }, fx.saved)
  await f.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await f.waitForFunction((t) => document.querySelector('[data-test=ws-doc-doctitle]')?.textContent?.trim() === t, { timeout: STEP }, 'Start Top Doc')

  await nav(f, `/workspace/docs?doc=${fx.start.doc}&view=doc#ws-doc-${fx.start.sub}`)
  await new Promise((r) => setTimeout(r, 2500))
  const firstGot = await readLanding(f, fx.start.doc, '', '', fx.start.sub)
  ok('in-app link with ?doc=<first> and subsection hash from bare /workspace/docs scrolls subsection to top',
    firstGot.title === 'Start Top Doc' && firstGot.sel === `d:${fx.start.doc}` && firstGot.gap !== null && Math.abs(firstGot.gap) <= 2
      && firstGot.scroll > 400 && firstGot.hash === `#ws-doc-${fx.start.sub}` && firstGot.status === '', firstGot)
  await f.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-link-opens-doc: ${failed} FAILED` : `qto-link-opens-doc: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
