// SPL-7509 (owner HUM-10, csitea #laskut bad383ac, poll answer C): the Qto
// grid view has a filter row under its column names (a contains text box for
// No., Title, Text and Meta, a Level select) and a value select per Meta key
// status, category and tag, offered only while the document holds that key.
// Seeds a seven-item document with status / category meta through the mock
// hub, opens it as ?view=grid and narrows it: Meta contains "status:open"
// (the colon-space fold finds "status: open"), Title contains, Level = 2, the
// status picker, Clear. No tag in the document = no tag picker. On a phone the
// same fields sit in the Filters sheet. RED on a grid with only the one
// free-text filter.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-grid-column-filters.test.mjs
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

/* [title, body, attrs, child of the item at this index (else the root)] */
const ITEMS = [
  ['Rent', 'monthly', { status: 'open', category: 'housing' }],
  ['Power', 'monthly', { status: 'done', category: 'housing' }],
  ['Phone', 'monthly', { status: 'open', category: 'telecom' }],
  ['Rent deposit', 'once', { status: 'done', category: 'housing' }, 0],
  ['Rent fee', 'once', { status: 'open', category: 'housing' }, 0],
  ['Phone case', 'once', { category: 'telecom' }, 2],
  ['Notes', 'no meta', {}],
]
const ALL = ['Rent', 'Rent deposit', 'Rent fee', 'Power', 'Phone', 'Phone case', 'Notes']

async function seed(p) {
  return p.evaluate(async (items) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'Filter grid' })
    let rev = d.rev
    const ids = []
    const ords = new Map()
    for (const [title, body, attrs, under] of items) {
      const anchor = under === undefined ? d.root : ids[under]
      const ord = (ords.get(anchor) ?? 0) + 1
      ords.set(anchor, ord)
      const r = await call('POST', `/${d.id}/items`, { rev, anchor, where: 'child', ord, title, body })
      rev = r.rev
      ids.push(r.item)
      if (Object.keys(attrs).length) await call('PATCH', `/${d.id}/items/${r.item}`, { rev: 1, field: 'attrs', value: JSON.stringify(attrs) })
    }
    return d.id
  }, ITEMS)
}

/** the visible rows' titles, once they equal want; the last seen list on a timeout */
async function titlesAre(p, want) {
  const read = () => p.evaluate(() => [...document.querySelectorAll('[data-test=ws-grid-row]')]
    .filter((r) => r.getBoundingClientRect().height > 0)
    .map((r) => r.querySelector('[data-test=ws-grid-title]')?.textContent?.trim()))
  const hit = await p.waitForFunction((want) => {
    const got = [...document.querySelectorAll('[data-test=ws-grid-row]')]
      .filter((r) => r.getBoundingClientRect().height > 0)
      .map((r) => r.querySelector('[data-test=ws-grid-title]')?.textContent?.trim())
    return JSON.stringify(got) === JSON.stringify(want)
  }, { timeout: STEP }, want).then(() => true).catch(() => false)
  return hit ? true : await read()
}

async function step(p, label, want) {
  const got = await titlesAre(p, want)
  const vals = got === true ? undefined : await p.$$eval('[data-test^=ws-grid-filter], [data-test^=ws-grid-pick-filter]', (els) => els.map((e) => `${e.getAttribute('data-test')}=${e.value}`))
  ok(`${label}: rows ${want.join(', ')}`, got === true, got === true ? undefined : { got, vals })
}

const options = (p, sel) => p.$eval(sel, (s) => [...s.options].map((o) => o.value)).catch(() => null)
const present = (p, sel) => p.$(sel).then((h) => Boolean(h))

async function clearText(p, sel) {
  await p.focus(sel)
  await p.keyboard.down('Control')
  await p.keyboard.press('a')
  await p.keyboard.up('Control')
  await p.keyboard.press('Backspace')
}

/* the mock answers the grid query as the hub does (R7 a-718 W1, W2): the
   status of each read, and the facet order on mixed values */
async function mockSpeaksHub(p, doc) {
  const got = await p.evaluate(async (doc) => {
    const call = window.__wsDocTreeCall
    const status = (q) => call('GET', `/${doc}/grid?${q}`).then(() => 200, (e) => e.status ?? 0)
    const out = {}
    for (const q of ['a.toString=x', 'facets=toString', 'f.toString=x', 'level=01', 'level=%2B1', 'level=1e1', 'level=0x1', 'level=1.0', 'level=2',
      'a.status=' + encodeURIComponent(' '.repeat(199) + 'xx')]) out[q] = await status(q)
    /* one code per item, then each item's own attrs back */
    const items = (await call('GET', `/${doc}/grid`)).items
    const codes = ['2', '10', '1a', '01', '1', 'B', '+1']
    for (const [i, x] of items.entries()) {
      const r = await call('PATCH', `/${doc}/items/${x.id}`, { rev: x.rev, field: 'attrs', value: JSON.stringify({ ...x.attrs, code: codes[i] }) })
      x.rev = r.item_rev
    }
    out.order = (await call('GET', `/${doc}/grid?facets=code`)).facets.code
    for (const x of items) await call('PATCH', `/${doc}/items/${x.id}`, { rev: x.rev, field: 'attrs', value: JSON.stringify(x.attrs) })
    return out
  }, doc)
  const want = { 'a.toString=x': 200, 'facets=toString': 200, 'f.toString=x': 400, 'level=01': 400, 'level=%2B1': 400, 'level=1e1': 400, 'level=0x1': 400, 'level=1.0': 400, 'level=2': 200 }
  const statuses = Object.fromEntries(Object.keys(want).map((k) => [k, got[k]]))
  ok('mock: prototype keys and strict level= answer as the hub', JSON.stringify(statuses) === JSON.stringify(want), statuses)
  const padded = 'a.status=' + encodeURIComponent(' '.repeat(199) + 'xx')
  ok('mock: a 201-character pick is a 400 before its spaces are trimmed', got[padded] === 400, got[padded])
  const order = ['01', '1', '2', '10', '+1', '1a', 'B']
  ok('mock: facets order numbers first, then text, as the hub', JSON.stringify(got.order) === JSON.stringify(order), got.order)
}

async function desktop(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const doc = await seed(p)
  await p.goto(base + `/workspace/docs?doc=${doc}&view=grid`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-grid-row]', { visible: true, timeout: STEP }).catch(() => null)
  await mockSpeaksHub(p, doc)
  await step(p, '1280px outline order', ALL)
  const row = await p.waitForSelector('[data-test=ws-grid-filters]', { visible: true, timeout: STEP }).then(() => true).catch(() => false)
  ok('1280px a filter row sits under the column names', row)
  if (!row) return p.close()
  const fields = await p.$$eval('[data-test=ws-grid-filters] [data-test^=ws-grid-filter-]', (els) => els.map((e) => e.getAttribute('data-test')))
  ok('1280px the row has No., Level, Title, Text, Meta', JSON.stringify(fields) === JSON.stringify(['ws-grid-filter-outline', 'ws-grid-filter-level', 'ws-grid-filter-title', 'ws-grid-filter-body', 'ws-grid-filter-meta']), fields)

  await p.type('[data-test=ws-grid-filter-meta]', 'STATUS:open')
  await step(p, '1280px Meta contains "STATUS:open"', ['Rent', 'Rent fee', 'Phone'])
  await p.type('[data-test=ws-grid-filter-title]', 'rent')
  await step(p, '1280px and Title contains "rent"', ['Rent', 'Rent fee'])
  await clearText(p, '[data-test=ws-grid-filter-meta]')
  await clearText(p, '[data-test=ws-grid-filter-title]')
  await step(p, '1280px text filters emptied', ALL)

  const levels = await options(p, '[data-test=ws-grid-filter-level]')
  ok('1280px the Level select offers All, 1, 2', JSON.stringify(levels) === JSON.stringify(['', '1', '2']), levels)
  await p.select('[data-test=ws-grid-filter-level]', '2')
  await step(p, '1280px Level = 2', ['Rent deposit', 'Rent fee', 'Phone case'])

  const st = await options(p, '[data-test=ws-grid-pick-filter-status]')
  ok('1280px the status picker offers All, done, open', JSON.stringify(st) === JSON.stringify(['', 'done', 'open']), st)
  ok('1280px a category picker, no tag picker (no tag in the document)',
    (await present(p, '[data-test=ws-grid-pick-filter-category]')) && !(await present(p, '[data-test=ws-grid-pick-filter-tag]')))
  await p.select('[data-test=ws-grid-pick-filter-status]', 'done')
  await step(p, '1280px and status = done', ['Rent deposit'])
  await p.click('[data-test=ws-grid-filter-clear]')
  await step(p, '1280px Clear filters', ALL)
  const lv = await p.$eval('[data-test=ws-grid-filter-level]', (s) => s.value).catch(() => null)
  ok('1280px Clear empties the Level select', lv === '', lv)
  await p.close()
}

async function phone(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const doc = await seed(p)
  await p.goto(base + `/workspace/docs?doc=${doc}&view=grid`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-grid-row]', { visible: true, timeout: STEP }).catch(() => null)
  await step(p, '390px outline order', ALL)
  const btn = await p.waitForSelector('[data-test=ws-grid-filters-open]', { visible: true, timeout: STEP }).then(() => true).catch(() => false)
  ok('390px a Filters button', btn)
  if (!btn) return p.close()
  await p.click('[data-test=ws-grid-filters-open]')
  await p.waitForSelector('[data-test=ws-grid-filters] [data-test=ws-grid-filter-meta]', { visible: true, timeout: STEP })
  await p.type('[data-test=ws-grid-filters] [data-test=ws-grid-filter-meta]', 'category: telecom')
  await step(p, '390px Meta contains "category: telecom"', ['Phone', 'Phone case'])
  await p.select('[data-test=ws-grid-filters] [data-test=ws-grid-filter-category]', 'housing')
  await step(p, '390px and category = housing', [])
  const none = await p.waitForSelector('[data-test=ws-grid-none]', { timeout: STEP }).then(() => true).catch(() => false)
  ok('390px "No items match" shows', none)
  await p.click('[data-test=ws-grid-filter-clear]')
  await step(p, '390px Clear filters', ALL)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await desktop(browser, server.base)
  await phone(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-grid-column-filters: ${failed} FAILED` : `qto-grid-column-filters: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
