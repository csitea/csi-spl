// SPL-7059: in the Qto doc view a heading with no paragraph, no code block
// and no picture draws no empty text box, so the next heading follows it
// closely (owner HUM-10, t1 00936653, msg 8a5d7fc3: "there should not be
// such a big gap between the titles for a title wiht no paragrph , nor code
// block in this qto view"). A writer still clicks under such a heading and
// types: the box opens on focus and the text is saved on the hub.
//
// Red before: every heading below level 1 (and a level-1 one whose body is
// only blanks) showed its open, bordered textarea (min-height 2rem plus
// padding), a gap of about 50 px before the next heading.
//
// The bound: from the bottom of an empty heading to the top of the next
// heading at most GAP_MAX px (the next heading's own 1.25rem top margin plus
// the closed 0.75rem click strip, as a level-1 heading had it before) and
// less than the gap after a heading with one line of text; the closed box at
// most BOX_MAX px high with a transparent border; in light, in dark and at
// phone width.
//
//   BASE_URL=<generated bundle> node tests/e2e/workspace-doc-empty-heading-gap.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'
import { newDocDialog, setDocView } from './lib/ws-docs-head.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
const GAP_MAX = 40
const BOX_MAX = 16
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

/** the mock hub's raw call (not the page's copy) */
const hub = (p, method, path, body) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), method, path, body)

/* title, depth, body: a level-1 heading whose body is only blanks and a
   level-2 one with none, each with subsections; headings with text as the control */
const PAGE = [
  ['Blank one', 1, '  \n'],
  ['Read', 2, 'Read the posts.'],
  ['Empty two', 2, ''],
  ['Deep', 3, 'Deep text.'],
  ['With text', 1, 'Some text.'],
]
const EMPTY = ['Blank one', 'Empty two']

/** per row: its title, the gap from its heading to the next heading, its text box */
const measure = (p) => p.evaluate(() => {
  const rows = [...document.querySelectorAll('[data-test=ws-doc-row]')]
  return rows.map((r, i) => {
    const h = r.querySelector('h3').getBoundingClientRect()
    const next = rows[i + 1]?.querySelector('h3').getBoundingClientRect()
    const box = r.querySelector('[data-test=ws-doc-text]')
    const cs = box && getComputedStyle(box)
    return {
      title: r.querySelector('[data-test=ws-doc-title]').value,
      gap: next ? Math.round(next.top - h.bottom) : null,
      box: box ? Math.round(box.getBoundingClientRect().height) : null,
      border: cs ? cs.borderTopColor : null,
    }
  })
})

const clear = (c) => c === 'transparent' || /rgba\(.*,\s*0\)$/.test(c ?? '')

async function check(p, label) {
  /* the pointer off the text, so no :hover border */
  await p.mouse.move(1, 1)
  const got = await measure(p)
  const empty = got.filter((g) => EMPTY.includes(g.title))
  const text = got.filter((g) => !EMPTY.includes(g.title) && g.gap !== null)
  const least = Math.min(...text.map((g) => g.gap))
  ok(`${label}: an empty heading draws no bordered box and the next heading follows within ${GAP_MAX} px, closer than after a heading with text`,
    empty.length === EMPTY.length && empty.every((g) => g.gap !== null && g.gap <= GAP_MAX && g.gap < least && (g.box === null || g.box <= BOX_MAX) && clear(g.border)), got)
  ok(`${label}: CONTROL: a heading with text still shows its text before the next heading`, text.length > 0 && text.every((g) => g.gap > GAP_MAX), text)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })

  await newDocDialog(p, { timeout: NAV_TIMEOUT })
  await p.type('[data-test=ws-docs-new-title]', 'E2E empty heading gap')
  await p.click('[data-test=ws-docs-create]')
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP })
  const doc = (await hub(p, 'GET', '')).docs.find((d) => d.title === 'E2E empty heading gap')
  let head = await hub(p, 'GET', '/' + doc.id)

  /* the starter outline out, then the page above */
  for (const it of (await hub(p, 'GET', `/${doc.id}/subtree`)).items.filter((x) => x.depth === 1)) {
    await hub(p, 'DELETE', `/${doc.id}/items/${it.id}?rev=${head.rev}`)
    head = await hub(p, 'GET', '/' + doc.id)
  }
  const last = []
  for (const [title, depth, body] of PAGE) {
    const anchor = depth === 1 ? head.root : last[depth - 1]
    const r = await hub(p, 'POST', `/${doc.id}/items`, { rev: head.rev, anchor, where: 'child', ord: 0, title, body })
    head = await hub(p, 'GET', '/' + doc.id)
    last[depth] = r.item
  }
  await setDocView(p, 'grid')
  await setDocView(p, 'doc')
  await p.waitForFunction((n) => document.querySelectorAll('[data-test=ws-doc-row]').length === n, { timeout: STEP }, PAGE.length).catch(() => null)
  const order = await p.$$eval('[data-test=ws-doc-row] [data-test=ws-doc-title]', (l) => l.map((e) => e.value))
  ok('the page is built as written', JSON.stringify(order) === JSON.stringify(PAGE.map((x) => x[0])), order)

  await check(p, 'light, 1280 px')
  await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'dark' }])
  await check(p, 'dark, 1280 px')
  await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }])
  await applyViewport(p, { width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP }).catch(() => null)
  await check(p, 'phone, 390 px')
  await applyViewport(p, { width: 1280, height: 800 })

  /* a writer clicks under the empty heading and types: the box opens, the hub has the text */
  await p.waitForFunction(() => [...document.querySelectorAll('[data-test=ws-doc-row]')]
    .some((r) => r.querySelector('[data-test=ws-doc-title]')?.value === 'Empty two'), { timeout: STEP }).catch(() => null)
  const rowId = await p.evaluate(() => [...document.querySelectorAll('[data-test=ws-doc-row]')]
    .find((r) => r.querySelector('[data-test=ws-doc-title]')?.value === 'Empty two')?.dataset.id ?? '')
  const row = `[data-test=ws-doc-row][data-id="${rowId}"]`
  const box = `${row} [data-test=ws-doc-text]`
  await p.evaluate((sel) => document.querySelector(sel)?.scrollIntoView({ block: 'center' }), row)
  await p.click(box)
  await p.waitForFunction((sel) => document.activeElement === document.querySelector(sel), { timeout: STEP }, box).catch(() => null)
  const opened = await p.$eval(box, (e) => ({ focused: document.activeElement === e, h: Math.round(e.getBoundingClientRect().height), ph: e.placeholder }))
  await p.keyboard.type('Typed under an empty heading.')
  await p.evaluate(() => document.activeElement?.blur())
  const want = 'Typed under an empty heading.'
  await p.waitForFunction(async (d, i, w) => (await window.__wsDocTreeCall('GET', `/${d}/subtree?item=${i}`)).items[0].body === w,
    { timeout: STEP, polling: 200 }, doc.id, rowId, want).catch(() => null)
  const saved = (await hub(p, 'GET', `/${doc.id}/subtree?item=${rowId}`)).items[0].body
  ok('a click under an empty heading opens its text box to write; the typed text is saved on the hub',
    opened.focused && opened.h > BOX_MAX && opened.ph !== '' && saved === want, { opened, saved })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-empty-heading-gap: ${failed} FAILED` : `workspace-doc-empty-heading-gap: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
