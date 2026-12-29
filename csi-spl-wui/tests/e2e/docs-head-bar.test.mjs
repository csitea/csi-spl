// SPL-8073 (owner HUM-10, t1 3f348d54): the docs page's bar with a document
// open, at 1440, 412 and 360 px, on the generated mock bundle:
//   order   left to right: the new-document plus, the topics' +T, the contents
//           toggle (the book), the file menu (msgs 44842c70, d7b80cc2); on a
//           phone Back stands before them
//   look    the plus has the size, shape, fill, shadow and icon of the
//           channel header's new-topic plus, read from that page (msg 2eefa6bc)
//   height  0.8 x the bar of master 99da6937b (msg 58425d50): 69 -> 55 px on a
//           desktop, 45 -> 36 px on a phone
//   taps    on a phone each control answers over a 44 x 44 px box
//   new     the plus opens the new-document dialog
//   tags    no tag field until +T; +T shows the tags with the field focused,
//           +T with text saves it and keeps them open, +T with none hides
//           them, Escape hides them and focuses +T; nothing moves the title
//   close   SPL-9047: +T with a refused word, a tag the document has, or a
//           save the hub refuses, empties the field, so the next +T hides the
//           tags, as on a topic; the same steps run on a topic as the control
//   list    a phone's list keeps its floating 56 px + (SPL-992) and no +T
// Control: on master 99da6937b the bar has no plus and no +T, so order, look,
// new and tags FAIL, and height measures 69 / 45. On master 29ff7edbe the
// docs' close checks FAIL (the text stays, +T never hides the tags) and the
// topic's pass.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/docs-head-bar.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
/* the bar's height on master 99da6937b, its 1 px line included */
const BEFORE = { desktop: 69, phone: 45 }
const PLUS = '[data-test=ws-docs-new]'
const ADD = '[data-test=ws-docs-tag-add]'
const BOOK = '[data-test=ws-doc-toc-toggle]'
const FILE = '[data-test=ws-doc-file-btn]'
const INPUT = '[data-test=doc-tag-input]'
const TOPIC_ID = 'ffffffff-ffff-4fff-8fff-ffffffffffff' // a topic of #alerts (mock-ids.ts)
const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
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

/** fn(arg) in the page until it is truthy: its value, or null when the time runs out */
const until = (p, fn, arg, ms = STEP) => p.waitForFunction(fn, { timeout: ms, polling: 50 }, arg).then((h) => h.jsonValue(), () => null)
const seen = (p, sel) => p.$eval(sel, (e) => e.getBoundingClientRect().width > 1).catch(() => false)
const click = (p, sel) => p.click(sel).then(() => true, () => false)
const focused = (p) => p.evaluate(() => document.activeElement?.getAttribute('data-test') ?? '')
const chips = (p) => p.$$eval('[data-test=doc-tag-chip]', (els) => els.map((e) => e.getAttribute('data-tag')))
const titleTop = (p) => p.$eval('[data-test=ws-doc-doctitle]', (e) => Math.round(e.getBoundingClientRect().top * 10) / 10).catch(() => null)

/** the round plus `sel` as it is drawn */
const look = (p, sel) => p.$eval(sel, (el) => {
  const s = getComputedStyle(el)
  const r = el.getBoundingClientRect()
  const svg = el.querySelector('svg')?.getBoundingClientRect()
  return { w: r.width, h: r.height, icon: svg?.width ?? 0, radius: s.borderRadius, bg: s.backgroundColor, color: s.color, shadow: s.boxShadow, border: s.borderTopWidth }
}).catch(() => null)

/** the bar's box and its drawn controls, left to right */
const bar = (p) => p.evaluate(() => {
  const head = document.querySelector('[data-test=ws-docs-page] .wsdocs-head')
  const hb = head.getBoundingClientRect()
  return {
    h: Math.round(hb.height * 10) / 10,
    over: head.scrollWidth - head.clientWidth,
    ids: [...head.querySelectorAll('button')].map((b) => ({ id: b.dataset.test || b.dataset.testid, r: b.getBoundingClientRect() }))
      .filter((b) => b.r.width > 1).sort((a, b) => a.r.x - b.r.x).map((b) => b.id),
  }
})

/** for each control: what a 44 x 44 px box around its icon's middle, held inside the page's top edge, answers to */
const taps = (p, sels) => p.evaluate((sels) => {
  const top = document.querySelector('[data-test=ws-docs-page] .wsdocs-head').getBoundingClientRect().top
  return sels.map((sel) => {
    const el = document.querySelector(sel)
    if (!el) return { sel, missing: true }
    const r = el.querySelector('svg').getBoundingClientRect()
    const b = el.getBoundingClientRect()
    /* the small pills' boxes are centred on the whole pill */
    const x = b.width < 44 ? b.left + b.width / 2 : r.left + r.width / 2
    const miss = []
    /* the middle and its four edges, then the corners 4 px in: a button's
       8 px round corner (--radius-sm) answers to nothing at its very tip */
    for (const [dx, dy] of [[0, 22], [-21, 22], [21, 22], [0, 1], [0, 43], [-18, 4], [18, 4], [-18, 40], [18, 40]]) {
      const hit = document.elementFromPoint(x + dx, top + dy)
      if (!hit || !el.contains(hit)) miss.push([dx, dy, hit?.className?.toString?.() ?? ''])
    }
    return { sel, miss }
  })
}, sels)

async function open(browser, viewport) {
  const p = await browser.newPage()
  await p.setViewport(viewport)
  await p.evaluateOnNewDocument((member) => {
    localStorage.setItem('spool.mock.session', JSON.stringify(member))
    localStorage.setItem('spool.was-signed-in', '1')
  }, MEMBER)
  return p
}

async function makeDoc(p, title) {
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV })
  return p.evaluate(async (title) => {
    const call = window.__wsDocTreeCall
    const made = await call('POST', '', { title })
    const h = await call('GET', '/' + made.id)
    await call('POST', `/${made.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'E2E section', body: 'Synthetic text.' })
    return made.id
  }, title)
}

async function tagChecks(p, at) {
  check(`${at} tags: no tag field until +T`, !(await seen(p, INPUT)) && !(await seen(p, '[data-test=ws-docs-tags-slot]')) && await seen(p, ADD))
  const before = await titleTop(p)
  await click(p, ADD)
  await p.waitForSelector(INPUT, { visible: true, timeout: STEP }).catch(() => null)
  const state = await p.$eval(ADD, (e) => e.getAttribute('aria-expanded')).catch(() => '')
  check(`${at} tags: +T shows them, the field focused`, state === 'true' && (await focused(p)) === 'doc-tag-input', { state, focus: await focused(p) })
  check(`${at} tags: opening them moves nothing`, before !== null && (await titleTop(p)) === before, { before, after: await titleTop(p) })
  await p.keyboard.type('Q4 Plan')
  await click(p, ADD)
  const saved = await until(p, () => [...document.querySelectorAll('[data-test=doc-tag-chip]')].some((e) => e.dataset.tag === 'q4-plan'))
  await until(p, () => document.activeElement?.getAttribute('data-test') === 'doc-tag-input')
  check(`${at} tags: +T with text saves it, the tags stay open, the field is focused again`, saved && (await focused(p)) === 'doc-tag-input' && (await p.$eval(INPUT, (e) => e.value)) === '', { chips: await chips(p), focus: await focused(p) })
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/docs-head-bar-${at}-tags.png` })
  await click(p, ADD)
  const hidden = await until(p, () => !document.querySelector('[data-test=ws-docs-tags-slot]'))
  check(`${at} tags: +T with no text hides them`, hidden && (await titleTop(p)) === before, { hidden })
  await click(p, ADD)
  const kept = await until(p, () => Boolean(document.querySelector('[data-test=doc-tag-chip][data-tag=q4-plan]')))
  await p.keyboard.press('Escape')
  const esc = await until(p, () => !document.querySelector('[data-test=ws-docs-tags-slot]'))
  check(`${at} tags: shown again they hold the saved tag; Escape hides them, the focus on +T`, kept && esc && (await focused(p)) === 'ws-docs-tag-add', { kept, esc, focus: await focused(p) })
}

const DOCS = { name: 'docs', add: ADD, bar: '[data-test=doc-tags]', input: INPUT, chip: '[data-test=doc-tag-chip]' }
const TOPIC = {
  name: 'topic', add: 'aside[data-pane=topic] [data-testid=topic-tag-add-btn]', bar: '[data-testid=topic-tags-bar]',
  input: '[data-testid=topic-tag-input]', chip: '[data-testid=topic-tag-chip]',
}

/** open the tags, type `text`, click +T: the field is empty and the tags still open; one more +T hides them */
async function closesAfter(p, at, ui, what, text) {
  if (!(await seen(p, ui.bar))) await click(p, ui.add)
  await p.waitForSelector(ui.input, { visible: true, timeout: STEP }).catch(() => null)
  await p.focus(ui.input).catch(() => null)
  await p.keyboard.type(text)
  await click(p, ui.add)
  const emptied = await until(p, (sel) => { const e = document.querySelector(sel); return Boolean(e) && e.value === '' && !e.disabled }, ui.input, 3000)
  await click(p, ui.add)
  const hidden = await until(p, (sel) => !document.querySelector(sel), ui.bar, 3000)
  check(`${at} close, ${ui.name}: after +T on ${what} the field is empty and the next +T hides the tags`, emptied && hidden, { emptied, hidden })
  if (hidden) return
  /* leave no text behind for the next check */
  await p.focus(ui.input).catch(() => null)
  await p.keyboard.press('Escape')
}

/** a topic and a document close their tags the same way (SPL-9047) */
async function closeChecks(p, at, ui) {
  check(`${at} close, ${ui.name}: the tags are hidden on load`, await p.waitForSelector(ui.add, { visible: true, timeout: STEP }).then(Boolean, () => false) && !(await seen(p, ui.bar)))
  await closesAfter(p, at, ui, 'a refused word', '!!!')
  await closesAfter(p, at, ui, 'a new tag', 'zeta')
  await closesAfter(p, at, ui, 'a tag it has', 'zeta')
}

async function run(browser, viewport) {
  const at = String(viewport.width)
  const phone = viewport.width <= 820
  const p = await open(browser, viewport)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  const id = await makeDoc(p, `E2E head bar ${at}`)

  if (phone) {
    const fab = await p.$eval(PLUS, (b) => ({ pos: getComputedStyle(b).position, w: b.getBoundingClientRect().width, right: innerWidth - b.getBoundingClientRect().right })).catch(() => null)
    check(`${at} list: the floating 56 px + stays, no +T`, fab?.pos === 'fixed' && fab.w === 56 && fab.right === 16 && !(await seen(p, ADD)), fab)
  }

  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(BOOK, { visible: true, timeout: STEP }).catch(() => null)
  await p.waitForSelector('[data-test=ws-doc-doctitle]', { visible: true, timeout: STEP }).catch(() => null)
  const b = await bar(p)
  const want = [...(phone ? ['mobile-back'] : []), 'ws-docs-new', 'ws-docs-tag-add', 'ws-doc-toc-toggle', 'ws-doc-file-btn']
  check(`${at} order: ${want.join(', ')}`, JSON.stringify(b.ids) === JSON.stringify(want), b.ids)
  const was = phone ? BEFORE.phone : BEFORE.desktop
  check(`${at} height: 0.8 x ${was} px, +- 0.5`, Math.abs(b.h - was * 0.8) <= 0.5 && b.over <= 0, b)
  if (phone) {
    const t = await taps(p, ['[data-test=ws-docs-page] [data-testid=mobile-back]', PLUS, ADD, BOOK, FILE])
    check(`${at} taps: each control answers over 44 x 44 px`, t.every((x) => x.miss && x.miss.length === 0), t)
  }
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/docs-head-bar-${at}.png` })
  const mine = await look(p, PLUS)

  await tagChecks(p, at)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV })
  await closeChecks(p, at, DOCS)

  await click(p, PLUS)
  check(`${at} new: the plus opens the new-document dialog`, await p.waitForSelector('[data-test=ws-docs-new-title]', { visible: true, timeout: 5000 }).then(Boolean, () => false))

  /* the hub refuses the write: the document was deleted under the open page */
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(ADD, { visible: true, timeout: STEP }).catch(() => null)
  const gone = await p.evaluate(async (id) => {
    const call = window.__wsDocTreeCall
    await call('DELETE', `/${id}?rev=${(await call('GET', '/' + id)).rev}`)
    return call('GET', '/' + id).then(() => false, () => true)
  }, id)
  check(`${at} close, docs: the document is gone at the hub, its page still open`, gone && await seen(p, ADD), { gone })
  await closesAfter(p, at, DOCS, 'a save the hub refuses', 'omega')

  await p.goto(`${server.base}/channel/alerts?topic=${TOPIC_ID}`, { waitUntil: 'networkidle2', timeout: NAV })
  await closeChecks(p, at, TOPIC)

  await p.goto(`${server.base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-test=feed-header-new-topic]', { visible: true, timeout: STEP }).catch(() => null)
  const topic = await look(p, '[data-test=feed-header-new-topic]')
  /* SPL-9801: the channel's stands on a coloured bar and has that bar's button colours */
  const shape = (l) => l && JSON.stringify([l.w, l.h, l.icon, l.radius, l.shadow])
  check(`${at} look: the plus is the new-topic plus, same size and shape`, topic && shape(mine) === shape(topic), { mine, topic })
  check(`${at} no page error`, errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const vp of [{ width: 1440, height: 900 }, { width: 412, height: 915, isMobile: true, hasTouch: true }, { width: 360, height: 740, isMobile: true, hasTouch: true }]) {
    console.log(`-- ${vp.width}x${vp.height}`)
    await run(browser, vp)
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `docs-head-bar: ${failed} FAILED` : `docs-head-bar: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
