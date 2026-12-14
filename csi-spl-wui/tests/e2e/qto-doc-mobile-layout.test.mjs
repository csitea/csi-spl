// SPL-7384 (owner HUM-10, t1 topic f516f9d9): mobile layout (<= 820 px) of
// the Qto doc view (/workspace/docs), five points:
//
// 1. Drill-down header: the document title sits on the top row next to the
//    Back button, about 5 mm (~19 px) after it, never wrapping below Back.
// 2. No Edit button on mobile (no ws-docs-drill-open); a double-tap /
//    double-click on a section row (or the drilled title) opens the document
//    for editing, while a single tap on a parent section still drills into it.
// 3. The subsection list starts about 5 mm (~19 px) from the left edge for
//    every row (both parent rows with subsections and leaf rows, aligned on
//    the same icon column; parent chevrons sit at the trailing edge).
// 4. Scrolling the Qto doc on mobile (both the subsection list and the open
//    document) hides the top bar and the section strip (Docs, Archive, Help,
//    Settings, ...) as the topics view does, and a scroll up brings them back
//    (SPL-7996, owner HUM-10 t1 7f75b126 msg 8053fac4, which replaces the
//    "persistent bars" of SPL-7384). An open contents drop-down stays painted
//    at its place through the swipe (the SPL-6106 rule: a sheet is never
//    hidden or shifted by the bars).
// 5. Open doc body: left white space is twice the right white space (28 px vs
//    14 px on the doc container and paragraph box, 36 px vs 18 px on the
//    table/text inside), with the section dots still on screen and no
//    horizontal overflow. Desktop (> 820 px) stays unchanged.
//
// Control on master 6622ff4769: all five points FAIL on mobile (the long title
// wraps below Back, the Edit button is present, double-tap on a parent section
// drills instead of opening the doc, leaf subsections sit at ~50 px from the
// left edge, wheel-down hides both bars, and doc padding is 44 px / 8 px).
// Control for the new point 4 on master 708c98d11: a swipe down on the drill
// list and on the open doc leaves both bars painted (the SPL-7384 exclusion).
//
//   node tests/e2e/qto-doc-mobile-layout.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-mobile-layout.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const LONG_TITLE = 'Secret rotation: initial plan of actions'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const pause = (ms) => new Promise((r) => setTimeout(r, ms))
const shot = (p, name) => (process.env.SHOT_DIR ? p.screenshot({ path: `${process.env.SHOT_DIR}/qto-mobile-layout-${name}.png` }) : null)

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

async function seedLongDoc(p) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const hub = (m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)
  const made = await hub('POST', '', { title: LONG_TITLE })
  let head = await hub('GET', '/' + made.id)
  const intro = await hub('POST', `/${made.id}/items`, {
    rev: head.rev, anchor: head.root, where: 'child', ord: 1,
    title: 'Introduction', body: '| Term | Description |\n|---|---|\n| Alpha | Synthetic table cell for width measurement. |\n| Beta | Second row for left/right padding verification. |',
  })
  head = await hub('GET', '/' + made.id)
  const scope = await hub('POST', `/${made.id}/items`, { rev: head.rev, anchor: intro.item, where: 'child', ord: 1, title: 'Scope', body: 'Scope body text.' })
  head = await hub('GET', '/' + made.id)
  await hub('POST', `/${made.id}/items`, { rev: head.rev, anchor: scope.item, where: 'child', ord: 1, title: 'In scope', body: 'In scope detail.' })
  head = await hub('GET', '/' + made.id)
  const audience = await hub('POST', `/${made.id}/items`, { rev: head.rev, anchor: intro.item, where: 'child', ord: 2, title: 'Audience', body: 'Audience body text.' })
  head = await hub('GET', '/' + made.id)
  await hub('POST', `/${made.id}/items`, { rev: head.rev, anchor: audience.item, where: 'child', ord: 1, title: 'Operators', body: 'Operators detail.' })
  head = await hub('GET', '/' + made.id)
  for (let i = 2; i <= 23; i++) {
    const title = i === 2 ? 'Principles' : i === 3 ? 'Operational rotation runbook and long-title overflow verification for mobile lists' : `Section ${i}`
    await hub('POST', `/${made.id}/items`, {
      rev: head.rev, anchor: head.root, where: 'child', ord: i,
      title, body: `Synthetic paragraph for ${title}. `.repeat(16),
    })
    head = await hub('GET', '/' + made.id)
  }
  return { id: made.id, introId: intro.item }
}

const readBars = (p) => p.evaluate(() => {
  const paints = (el) => {
    if (!el) return false
    const r = el.getBoundingClientRect()
    const cs = getComputedStyle(el)
    if (cs.display === 'none' || cs.visibility === 'hidden' || !(r.width > 0 && r.height > 0) || r.bottom <= 0) return false
    const hit = document.elementFromPoint(Math.min(r.left + r.width / 2, innerWidth - 1), r.top + r.height / 2)
    return Boolean(hit) && (el.contains(hit) || hit.contains(el))
  }
  const bar = document.querySelector('.app-frame > header.top-bar')
  const strip = document.querySelector('[data-testid=sidebar-rail]')
  const shell = document.querySelector('.spool-shell')
  const sc = document.querySelector('[data-test=ws-docs-page] .wsdocs-body')
  return {
    barsHidden: document.querySelector('.app-frame')?.getAttribute('data-mobile-bars-hidden') ?? null,
    stripHidden: shell?.getAttribute('data-mobile-strip-hidden') ?? null,
    barPainted: paints(bar),
    stripPainted: paints(strip),
    stripTop: strip ? Math.round(strip.getBoundingClientRect().top) : null,
    scrollTop: sc ? Math.round(sc.scrollTop) : 0,
    scrollMax: sc ? Math.round(sc.scrollHeight - sc.clientHeight) : 0,
    scroller: sc ? (() => { const r = sc.getBoundingClientRect(); return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) } })() : null,
  }
})

/* a real CDP touch swipe at `at`: dy < 0 moves the finger up (scrolls down) */
async function swipe(p, at, dy) {
  const cdp = await p.createCDPSession()
  const pt = (y) => [{ x: at.x, y: Math.round(y), id: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(at.y) })
  for (let i = 1; i <= 6; i++) { await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(at.y + (dy * i) / 6) }); await pause(16) }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach()
}

/* waits, bounded, for both bars to reach `away` (true: hidden and not
   painted; false: shown and painted); the last reading either way, and the
   case asserts it */
async function barsTo(p, away, max = 3000) {
  const end = Date.now() + max
  let b = await readBars(p)
  const done = (x) => away
    ? x.barsHidden === '1' && x.stripHidden === '1' && !x.barPainted && !x.stripPainted
    : x.barsHidden === null && x.stripHidden === null && x.barPainted && x.stripPainted
  while (!done(b) && Date.now() < end) { await pause(100); b = await readBars(p) }
  return b
}

/* P4: a swipe down hides both bars, a swipe up brings them back painted at
   the same place; the scroller's centre is re-read, the pane grew */
async function checkSwipe(p, tag, where) {
  const b0 = await barsTo(p, false)
  if (!b0.scroller) { ok(`${tag} [P4 ${where}]: a doc scroller to swipe`, false, b0); return }
  await swipe(p, b0.scroller, -320)
  const b1 = await barsTo(p, true)
  ok(`${tag} [P4 ${where}]: a swipe down hides the top bar and the section strip, as the topics view does`,
    b1.scrollTop > 80 && b1.barsHidden === '1' && b1.stripHidden === '1' && !b1.barPainted && !b1.stripPainted, { before: b0, after: b1 })
  await pause(500)
  await swipe(p, b1.scroller ?? b0.scroller, 160)
  const b2 = await barsTo(p, false)
  ok(`${tag} [P4 ${where}]: a swipe up brings both bars back, painted at the same y`,
    b2.barsHidden === null && b2.stripHidden === null && b2.barPainted && b2.stripPainted && b2.stripTop === b0.stripTop, { before: b0, after: b2 })
}

/* P4 (SPL-6106 rule): the bars going must not hide or shift a sheet over the
   doc. The phone contents drop-down is one: open it, swipe the doc, and it is
   still painted at the same place */
async function checkTocStays(p, tag) {
  const b0 = await barsTo(p, false)
  /* a tap that lands on a fling only stops it: wait for the swipe's fling to end */
  let y = -1
  for (let i = 0; i < 30; i++) {
    const now = (await readBars(p)).scrollTop
    if (now === y) break
    y = now
    await pause(150)
  }
  await p.tap('[data-test=ws-doc-toc-toggle]')
  const open = await p.waitForSelector('[data-test=ws-doc-toc]', { visible: true, timeout: STEP }).then(() => true, () => false)
  const toc = () => p.evaluate(() => {
    const el = document.querySelector('[data-test=ws-doc-toc]')
    if (!el) return null
    const r = el.getBoundingClientRect()
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
    return { top: Math.round(r.top), left: Math.round(r.left), painted: Boolean(hit && el.contains(hit)) }
  })
  const t0 = await toc()
  /* swipe left of the drop-down, on the doc itself */
  const at = b0.scroller && t0 ? { x: Math.max(8, Math.round(t0.left / 2)), y: b0.scroller.y } : null
  if (at) await swipe(p, at, -320)
  await pause(800)
  const t1 = await toc()
  ok(`${tag} [P4 toc]: a swipe on the doc leaves the open contents drop-down painted at the same place`,
    open && Boolean(at) && t0?.painted && t1?.painted && t1.top === t0.top && t1.left === t0.left, { open, t0, t1, bars: await readBars(p) })
  if (open) await p.tap('[data-test=ws-doc-toc-close]')
}

async function doubleTapRow(p, name) {
  const pt = await p.evaluate((name) => {
    const row = [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')].find((el) => el.textContent.trim() === name)
    if (!row) return null
    const r = row.getBoundingClientRect()
    return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) }
  }, name)
  if (!pt) return false
  await p.touchscreen.tap(pt.x, pt.y)
  await pause(80)
  await p.touchscreen.tap(pt.x, pt.y)
  return true
}

async function checkPhone(browser, vp) {
  const tag = `${vp.width}x${vp.height}`
  console.log(`-- ${tag} phone`)
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.evaluateOnNewDocument(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
  })
  const { id, introId } = await seedLongDoc(p)

  /* Screen A: drilled into the document (?in=d:<id>) */
  await p.goto(`${server.base}/workspace/docs?in=d:${id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForFunction((want) => document.querySelector('[data-test=ws-docs-heading]')?.textContent?.trim() === want
    && document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]').length >= 20, { timeout: STEP }, LONG_TITLE).catch(() => null)

  const drill = await p.evaluate(() => {
    const back = document.querySelector('[data-test=ws-docs-page] [data-testid=mobile-back]')
    const h2 = document.querySelector('[data-test=ws-docs-heading]')
    const editBtn = document.querySelector('[data-test=ws-docs-drill-open]')
    const anyEditBtn = [...document.querySelectorAll('[data-test=ws-docs-page] .wsdocs-head button')]
      .filter((b) => b.getBoundingClientRect().width > 0 && /^edit$/i.test(b.textContent.trim())).length
    const nav = document.querySelector('[data-test=ws-docs-page] .qto-tree--sub')
    const nb = nav?.getBoundingClientRect()
    const rows = [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')]
    const parent = rows.find((el) => el.textContent.trim() === 'Introduction')
    const leaf = rows.find((el) => el.textContent.trim() === 'Principles')
    const parentIcon = parent?.querySelector('.ftree__icon')
    const parentChev = parent?.querySelector('[data-test=file-tree-toggle]')
    const leafIcon = leaf?.querySelector('.ftree__icon')
    const bb = back?.getBoundingClientRect()
    const hb = h2?.getBoundingClientRect()
    const pib = parentIcon?.getBoundingClientRect()
    const pcb = parentChev?.getBoundingClientRect()
    const ib = leafIcon?.getBoundingClientRect()
    const siblingIconLefts = rows.slice(0, 6).map((el) => {
      const r = el.querySelector('.ftree__icon')?.getBoundingClientRect()
      return r ? Math.round(r.left) : null
    }).filter((x) => x !== null)
    const iconSpread = siblingIconLefts.length >= 2 ? Math.max(...siblingIconLefts) - Math.min(...siblingIconLefts) : null
    return {
      back: bb ? { left: Math.round(bb.left), right: Math.round(bb.right), top: Math.round(bb.top), bottom: Math.round(bb.bottom) } : null,
      h2: hb ? { left: Math.round(hb.left), right: Math.round(hb.right), top: Math.round(hb.top), bottom: Math.round(hb.bottom) } : null,
      gap: bb && hb ? Math.round(hb.left - bb.right) : null,
      sameRow: Boolean(bb && hb && hb.left >= bb.right - 1 && hb.top < bb.bottom - 4),
      editBtn: Boolean(editBtn) || anyEditBtn > 0,
      navWidth: nb ? Math.round(nb.width) : null,
      navFits: Boolean(nb && nb.width > 0 && nb.width <= window.innerWidth),
      parentIconLeft: pib ? Math.round(pib.left) : null,
      parentChev: pcb ? { left: Math.round(pcb.left), right: Math.round(pcb.right), width: Math.round(pcb.width) } : null,
      parentChevTrailing: Boolean(pib && pcb && pcb.width > 0 && pcb.left > pib.right && pcb.right <= window.innerWidth),
      leafIconLeft: ib ? Math.round(ib.left) : null,
      siblingIconLefts,
      iconSpread,
      xOverflow: document.documentElement.scrollWidth - window.innerWidth,
    }
  })
  await shot(p, `${vp.width}-drill`)
  ok(`${tag} [P1]: title sits next to Back on the top row, ~5 mm (17..21 px) after it`,
    drill.sameRow && drill.gap !== null && drill.gap >= 17 && drill.gap <= 21 && drill.xOverflow <= 0, drill)
  ok(`${tag} [P2]: no Edit button exists on mobile`, !drill.editBtn, { editBtn: drill.editBtn })
  ok(`${tag} [P3]: leaf subsection row starts ~5 mm (16..22 px) from the left edge`,
    drill.leafIconLeft !== null && drill.leafIconLeft >= 16 && drill.leafIconLeft <= 22, { leafIconLeft: drill.leafIconLeft })
  ok(`${tag} [P3]: parent subsection row starts ~5 mm (16..22 px), aligns with leaf siblings, chevron on screen, nav fits viewport`,
    drill.parentIconLeft !== null && drill.parentIconLeft >= 16 && drill.parentIconLeft <= 22
    && drill.iconSpread !== null && drill.iconSpread <= 1
    && drill.parentChevTrailing
    && drill.navFits,
    { navWidth: drill.navWidth, parentIconLeft: drill.parentIconLeft, leafIconLeft: drill.leafIconLeft, iconSpread: drill.iconSpread, parentChev: drill.parentChev, siblingIconLefts: drill.siblingIconLefts })

  /* P4 on Screen A: swipe the subsection list down -> both bars away; up -> back */
  await checkSwipe(p, tag, 'drill')

  /* P2 interaction: reload doc drill level at scrollTop 0, single tap drills; double-tap opens */
  await p.goto(`${server.base}/workspace/docs?in=d:${id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForFunction(() => [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')].some((e) => e.textContent.trim() === 'Introduction'), { timeout: STEP }).catch(() => null)
  const introRow = await p.evaluateHandle(() => [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')].find((el) => el.textContent.trim() === 'Introduction') || null)
  if (await introRow.evaluate((el) => Boolean(el))) await introRow.tap()
  const drilled = await p.waitForFunction(() => new URL(location.href).searchParams.get('in')?.startsWith('i:')
    && [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')].map((e) => e.textContent.trim()).join('|') === 'Scope|Audience', { timeout: STEP }).then(() => true, () => false)
  ok(`${tag} [P2]: single tap on parent section still drills into subsections`, drilled, p.url())
  ok(`${tag} [P2]: drilled subsection level also has no Edit button`, !(await p.$('[data-test=ws-docs-drill-open]')))

  const subParents = await p.evaluate(() => {
    const rows = [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')]
    const items = rows.map((el) => {
      const ir = el.querySelector('.ftree__icon')?.getBoundingClientRect()
      const cr = el.querySelector('[data-test=file-tree-toggle]')?.getBoundingClientRect()
      return {
        name: el.textContent.trim(),
        iconLeft: ir ? Math.round(ir.left) : null,
        chevTrailing: Boolean(ir && cr && cr.width > 0 && cr.left > ir.right && cr.right <= window.innerWidth),
      }
    })
    const lefts = items.map((x) => x.iconLeft).filter((x) => x !== null)
    return { items, spread: lefts.length >= 2 ? Math.max(...lefts) - Math.min(...lefts) : null }
  })
  ok(`${tag} [P3]: all-parent subsection level starts ~5 mm (16..22 px) and keeps icons aligned`,
    subParents.items.length === 2
    && subParents.items.every((x) => x.iconLeft !== null && x.iconLeft >= 16 && x.iconLeft <= 22 && x.chevTrailing)
    && subParents.spread !== null && subParents.spread <= 1,
    subParents)

  /* Double-tap on the drilled title opens the document for editing */
  const h2Pt = await p.$eval('[data-test=ws-docs-heading]', (el) => {
    const r = el.getBoundingClientRect()
    return { x: Math.round(r.left + Math.min(40, r.width / 2)), y: Math.round(r.top + r.height / 2) }
  })
  await p.touchscreen.tap(h2Pt.x, h2Pt.y)
  await pause(80)
  await p.touchscreen.tap(h2Pt.x, h2Pt.y)
  const titleOpened = await p.waitForSelector('[data-test=ws-doc-view]', { visible: true, timeout: STEP }).then(() => true, () => false)
  ok(`${tag} [P2]: double-tap on drilled title opens the document for editing`, titleOpened && new URL(p.url()).searchParams.get('doc') === id, p.url())

  /* Back to doc drill level, then double-tap on parent section row opens the doc at that section */
  await p.goto(`${server.base}/workspace/docs?in=d:${id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForFunction(() => [...document.querySelectorAll('[data-test=ws-docs-page] [data-test=file-tree-row]')].some((e) => e.textContent.trim() === 'Introduction'), { timeout: STEP }).catch(() => null)
  await doubleTapRow(p, 'Introduction')
  const rowOpened = await p.waitForSelector('[data-test=ws-doc-view]', { visible: true, timeout: STEP }).then(() => true, () => false)
  ok(`${tag} [P2]: double-tap on parent section row opens doc for editing at that section`,
    rowOpened && new URL(p.url()).searchParams.get('doc') === id && p.url().includes(`#ws-doc-${introId}`), p.url())

  /* Screen B: open doc (?doc=<id>&view=doc) */
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-para] table', { visible: true, timeout: STEP }).catch(() => null)

  const docGeo = await p.evaluate(() => {
    const doc = document.querySelector('[data-test=ws-doc-doc]')
    const para = document.querySelector('[data-test=ws-doc-para]')
    const tbl = document.querySelector('[data-test=ws-doc-para] .md-table')
    const dots = document.querySelector('[data-test=ws-doc-menu-btn]')
    const cs = doc ? getComputedStyle(doc) : null
    const pr = para?.getBoundingClientRect()
    const tr = tbl?.getBoundingClientRect()
    const dr = dots?.getBoundingClientRect()
    return {
      padL: cs ? Math.round(parseFloat(cs.paddingLeft)) : null,
      padR: cs ? Math.round(parseFloat(cs.paddingRight)) : null,
      paraL: pr ? Math.round(pr.left) : null,
      paraR: pr ? Math.round(window.innerWidth - pr.right) : null,
      tblL: tr ? Math.round(tr.left) : null,
      tblR: tr ? Math.round(window.innerWidth - tr.right) : null,
      dotsL: dr ? Math.round(dr.left) : null,
      xOverflow: document.documentElement.scrollWidth - window.innerWidth,
    }
  })
  await shot(p, `${vp.width}-doc`)
  ok(`${tag} [P5]: doc body left padding is twice its right padding`,
    docGeo.padL !== null && docGeo.padR > 0 && Math.abs(docGeo.padL - 2 * docGeo.padR) <= 1, docGeo)
  ok(`${tag} [P5]: paragraph and table left white space is twice right white space, dots on screen, no x-overflow`,
    docGeo.paraL !== null && docGeo.paraR > 0 && Math.abs(docGeo.paraL - 2 * docGeo.paraR) <= 1
    && docGeo.tblL !== null && docGeo.tblR > 0 && Math.abs(docGeo.tblL - 2 * docGeo.tblR) <= 2
    && docGeo.dotsL !== null && docGeo.dotsL >= 0 && docGeo.xOverflow <= 0, docGeo)

  /* P4 on Screen B: swipe the open doc down -> both bars away; up -> back */
  await checkSwipe(p, tag, 'doc')
  await shot(p, `${vp.width}-doc-scrolled`)
  await checkTocStays(p, tag)

  await p.close()
}

async function checkDesktop(browser) {
  console.log('-- 1280x800 desktop unchanged')
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  const { id } = await seedLongDoc(p)
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-doc-doc]', { visible: true, timeout: STEP }).catch(() => null)
  const desk = await p.evaluate(() => {
    const doc = document.querySelector('[data-test=ws-doc-doc]')
    const cs = doc ? getComputedStyle(doc) : null
    const tree = document.querySelector('#qto-file-tree [data-test=qto-file-tree]')
    return {
      padL: cs ? Math.round(parseFloat(cs.paddingLeft)) : null,
      padR: cs ? Math.round(parseFloat(cs.paddingRight)) : null,
      treeShown: Boolean(tree && tree.getBoundingClientRect().width > 0),
    }
  })
  ok('1280x800 desktop: side tree shown and doc padding stays symmetric',
    desk.treeShown && desk.padL !== null && Math.abs(desk.padL - desk.padR) <= 1, desk)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const vp of [
    { width: 360, height: 780, isMobile: true, hasTouch: true },
    { width: 390, height: 844, isMobile: true, hasTouch: true },
    { width: 412, height: 915, isMobile: true, hasTouch: true },
  ]) {
    await checkPhone(browser, vp)
  }
  await checkDesktop(browser)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-mobile-layout: ${failed}/${results.length} FAILED` : `qto-doc-mobile-layout: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
