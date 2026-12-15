// Spec 196 section 9 (SPL-7830): a Qto document's workspace tags. The open
// document's +T (SPL-8073; docs-head-bar.test.mjs holds its toggle) shows its
// tags as chips under the page header; the field adds
// one (Enter) or several ("a, b"), x removes one, and a chip opens the search
// tag:<name>, whose docs section holds the document.
//
// Checks, at 1440 px and 390 px (a phone), on a synthetic document:
//   add      "#Q4 Plan" + Enter shows the chip q4-plan; "billing, ops" adds two
//   reload   the chips are the hub's (still there after a reload)
//   search   tag:q4-plan lists the document in the docs section; tag:none-such does not
//   chip     the chip opens the search panel on tag:q4-plan
//   remove   x on q4-plan leaves billing and ops, and tag:q4-plan finds it no more
//   refusal  a word the slug rule refuses shows the bad-tag line, adds nothing
//   landing  a cold deep link to a heading of the tagged document ends with
//            the heading under the header (|gap| <= 2 px, the SPL-7071 rule)
//            and +T, then its lazy bar and tags arriving, move it nowhere; the
//            slot is one fixed row the bar fills (R7 of SPL-7830: the bar
//            mounting in the document's flow left the heading 39.6 px low)
// Control: on master the doc page has no [data-test=doc-tags] (the add check
// FAILs) and tag: never reaches the docs section (the search check FAILs).
// Landing control: the bar outside its fixed slot (0929fb177) FAILs the gap.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/doc-tags.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const INPUT = '[data-test=doc-tag-input]'
const results = []
function check(name, pass, ev) {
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

const hub = (p, m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)
const chips = (p) => p.$$eval('[data-test=doc-tag-chip]', (els) => els.map((e) => e.getAttribute('data-tag')))
const note = (p) => p.$eval('[data-test=doc-tag-note]', (e) => e.textContent.trim()).catch(() => '')
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
/* the docs section's document ids in the open search panel */
const docHits = (p) => p.$$eval('[data-test=search-results] [data-test=search-row][data-type=docs]', (els) => els.map((e) => e.getAttribute('data-key')))

/* the tags shown: a click on +T unless they are */
async function showTags(p) {
  await p.waitForSelector('[data-test=ws-docs-tag-add]', { visible: true, timeout: STEP })
  if (!(await p.$('[data-test=doc-tags]'))) await p.click('[data-test=ws-docs-tag-add]')
  await p.waitForSelector('[data-test=doc-tags]', { visible: true, timeout: STEP })
}

async function typeTag(p, text) {
  await p.waitForSelector(INPUT, { visible: true, timeout: STEP })
  await p.focus(INPUT)
  await p.keyboard.type(text)
  await p.keyboard.press('Enter')
}

async function openDoc(p, id) {
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV })
  await showTags(p)
}

/* the search panel on q; the docs rows once they settle */
async function searchDocs(p, q, want, ms = STEP) {
  await p.goto(`${server.base}/search?q=${encodeURIComponent(q)}`, { waitUntil: 'networkidle2', timeout: NAV })
  return until(() => docHits(p), want, ms)
}

async function run(browser, tag, viewport) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.setViewport(viewport)
  await p.evaluateOnNewDocument((member) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.was-signed-in', '1')
    } catch { /* no storage: the checks fail */ }
  }, MEMBER)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV })
  const made = await hub(p, 'POST', '', { title: `E2E tagged ${tag}` })
  const h = await hub(p, 'GET', '/' + made.id)
  /* one section: an empty document shows its "add the first item" state */
  await hub(p, 'POST', `/${made.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'E2E section', body: 'Synthetic text.' })
  const root = made.root
  await openDoc(p, made.id)

  await typeTag(p, '#Q4 Plan')
  const one = await until(() => chips(p), (c) => same(c, ['q4-plan']))
  check(`${tag} add: "#Q4 Plan" is the chip q4-plan`, same(one, ['q4-plan']), one)
  await typeTag(p, 'billing, ops')
  const three = await until(() => chips(p), (c) => c.length === 3)
  check(`${tag} add: "billing, ops" adds two`, same(three, ['billing', 'ops', 'q4-plan']), three)

  await openDoc(p, made.id)
  const kept = await until(() => chips(p), (c) => c.length === 3)
  check(`${tag} reload: the chips are the hub's`, same(kept, ['billing', 'ops', 'q4-plan']), kept)

  await typeTag(p, '!!!')
  const bad = await until(() => note(p), (n) => n !== '')
  check(`${tag} refusal: a word with no slug shows the bad-tag line`, bad !== '' && (await chips(p)).length === 3, { bad })

  /* the chip is a link to the search on its tag */
  const href = await p.$eval('[data-test=doc-tag-chip][data-tag=q4-plan] a', (a) => a.getAttribute('href')).catch(() => '')
  check(`${tag} chip: opens the search tag:q4-plan`, /\/search\?q=tag(%3A|:)q4-plan$/.test(href), { href })

  const key = `docs:${root}`
  const hits = await searchDocs(p, 'tag:q4-plan', (k) => k.includes(key))
  check(`${tag} search: tag:q4-plan lists the document`, hits.includes(key), hits)
  const none = await searchDocs(p, 'tag:none-such', () => false, 1500)
  check(`${tag} search control: tag:none-such does not`, !none.includes(key), none)

  await openDoc(p, made.id)
  await until(() => chips(p), (c) => c.length === 3)
  await p.click('[data-test=doc-tag-chip][data-tag=q4-plan] [data-test=doc-tag-remove]')
  const left = await until(() => chips(p), (c) => c.length === 2)
  check(`${tag} remove: x leaves billing and ops`, same(left, ['billing', 'ops']), left)
  const gone = await searchDocs(p, 'tag:q4-plan', (k) => !k.includes(key))
  check(`${tag} remove: tag:q4-plan finds it no more`, !gone.includes(key), gone)
  const still = await searchDocs(p, 'tag:billing', (k) => k.includes(key))
  check(`${tag} remove: tag:billing still finds it`, still.includes(key), still)

  /* the landing: sections enough to scroll, then a cold deep link to one far down */
  await openDoc(p, made.id)
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV })
  let rev = (await hub(p, 'GET', '/' + made.id)).rev
  let far = ''
  for (let i = 1; i <= 12; i++) {
    const r = await hub(p, 'POST', `/${made.id}/items`, { rev, anchor: root, where: 'child', ord: i, title: `E2E part ${i}`, body: `Paragraph ${i}. `.repeat(40) })
    rev = r.rev
    if (i === 10) far = r.item
  }
  /* another page first: a goto that changes only the hash would not load the doc again */
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV })
  await p.goto(`${server.base}/workspace/docs?doc=${made.id}&view=doc#ws-doc-${far}`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-test=ws-docs-tag-add]', { visible: true, timeout: STEP })
  await sleep(2500)
  const landing = () => p.evaluate((item) => {
    const h = document.getElementById('ws-doc-' + item)
    const tools = document.querySelector('[data-test=ws-doc-bar]')
    const bar = tools?.closest('.feed-header') ?? tools
    const slot = document.querySelector('[data-test=ws-docs-tags-slot]')
    const tall = (el) => (el ? Math.round(el.getBoundingClientRect().height * 10) / 10 : null)
    return {
      gap: h && bar ? Math.round((h.getBoundingClientRect().top - bar.getBoundingClientRect().bottom) * 10) / 10 : null,
      scroll: document.querySelector('.wsdocs-page .feed-body')?.scrollTop ?? -1,
      /* the row's height: 2rem, on a phone a 44 px tap and 4 px; its 1 px line included */
      row: innerWidth <= 820 ? 48 : parseFloat(getComputedStyle(document.documentElement).fontSize) * 2,
      slot: tall(slot),
      bar: tall(slot?.querySelector('[data-test=doc-tags]')),
    }
  }, far)
  const land = await landing()
  check(`${tag} landing: a deep-linked heading sits under the header`, land.gap !== null && Math.abs(land.gap) <= 2 && land.scroll > 500 && land.slot === null, land)
  await showTags(p)
  const two = await until(() => chips(p), (c) => c.length === 2)
  await sleep(500)
  const opened = await landing()
  check(`${tag} landing: +T and the tags arriving move it nowhere`, two.length === 2 && opened.gap === land.gap && opened.scroll === land.scroll, { land, opened })
  check(`${tag} landing: the tags slot is one fixed row, the bar fills it`, opened.slot !== null && Math.abs(opened.slot - opened.row) <= 0.5 && Math.abs(opened.bar - opened.slot) <= 1, opened)

  check(`${tag} no page error`, errors.length === 0, errors)
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/doc-tags-${tag}.png` })
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  console.log('-- 1440x900')
  await run(browser, '1440', { width: 1440, height: 900 })
  console.log('-- 390x844 phone')
  await run(browser, '390', { width: 390, height: 844, isMobile: true, hasTouch: true })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `doc-tags: ${failed} FAILED` : `doc-tags: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
