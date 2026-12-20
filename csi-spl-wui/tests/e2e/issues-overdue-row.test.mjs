// SPL-8739 (owner HUM-10, t1 a9b43eff msg 5fa61b0c: "the issues in the
// issues listing whould have reddish backround if they have by-passed their
// deadline") in a real browser on the mock tenant, light and dark:
//   - a wip issue past its deadline: its table row (1280 px) and its card
//     (412 px) carry data-overdue="true" and paint --color-overdue-row;
//   - a future deadline, a done one and a diss one past it, and no deadline
//     carry no data-overdue and no tint;
//   - hover paints over the tint;
//   - a row whose deadline passes while the page stays open turns red on the
//     page's minute clock (the page's 60 s interval runs every 500 ms here).
//
//   BASE_URL=<generated mock bundle> SHOT_DIR=/tmp/shots pnpm run test:e2e issues-overdue-row
import { mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { printPageLog, retryOnNetworkChanged, watchPage } from './lib/page-log.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  if (!pass) printPageLog(name)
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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function shot(p, name) {
  if (!process.env.SHOT_DIR) return
  mkdirSync(process.env.SHOT_DIR, { recursive: true })
  await p.screenshot({ path: join(process.env.SHOT_DIR, `issues-overdue-${name}.png`) })
}

const H = 3600_000
const TITLES = { over: 'O8739 overdue wip', future: 'O8739 future todo', done: 'O8739 overdue done', diss: 'O8739 overdue diss', none: 'O8739 no deadline', soon: 'O8739 due in seconds' }
function tasks(now) {
  const iso = (ms) => new Date(ms).toISOString()
  return [
    { title: TITLES.over, deadline: iso(now - 2 * H), status: 'wip' },
    { title: TITLES.future, deadline: iso(now + 48 * H), status: 'todo' },
    { title: TITLES.done, deadline: iso(now - 2 * H), status: 'done' },
    { title: TITLES.diss, deadline: iso(now - 2 * H), status: 'diss' },
    { title: TITLES.none, deadline: '', status: 'todo' },
    /* far enough ahead that the first paint is not red, near enough to pass while open */
    { title: TITLES.soon, deadline: iso(now + 8000), status: 'todo' },
  ]
}

async function openIssues(p, vp, theme) {
  await p.evaluateOnNewDocument((t, list) => {
    try {
      localStorage.setItem('spool-theme', t)
      localStorage.setItem('spool.mock.issues-due', JSON.stringify(list))
    } catch { /* private mode */ }
    /* the page's minute clock (useMinuteNow) ticks every 500 ms in this test */
    const real = window.setInterval.bind(window)
    window.setInterval = (fn, ms, ...a) => real(fn, ms === 60000 ? 500 : ms, ...a)
  }, theme, tasks(Date.now()))
  await retryOnNetworkChanged(`/issues at ${vp.width} px ${theme}`, async () => {
    await setPageViewport(p, vp)
    await p.goto(server.base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(p, vp)
    await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  })
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
}

/** per title: the item's data-overdue and its painted background */
const marks = (p, sel, titleSel, cellSel) => p.evaluate((s, ts, cs, titles) => {
  const out = {}
  for (const el of document.querySelectorAll(s)) {
    const t = el.querySelector(ts)?.textContent?.trim() || ''
    const k = Object.keys(titles).find((x) => titles[x] === t)
    if (!k) continue
    const paint = cs ? el.querySelector(cs) : el
    out[k] = { overdue: el.getAttribute('data-overdue'), bg: getComputedStyle(paint).backgroundColor }
  }
  return out
}, sel, titleSel, cellSel, TITLES)

/** --color-overdue-row as the browser paints it */
const tint = (p) => p.evaluate(() => {
  const d = document.createElement('div')
  d.style.background = 'var(--color-overdue-row)'
  document.body.appendChild(d)
  const c = getComputedStyle(d).backgroundColor
  d.remove()
  return c
})

async function desk(browser, theme) {
  console.log(`-- table 1280x900 ${theme}`)
  const p = watchPage(await browser.newPage(), `issues-overdue-${theme}`)
  await openIssues(p, { width: 1280, height: 900 }, theme)
  await p.waitForFunction((t) => [...document.querySelectorAll('[data-test=issues-row] .issues-title')].some((e) => e.textContent.trim() === t), { timeout: 15000 }, TITLES.over)
  const red = await tint(p)
  const m = await marks(p, '[data-test=issues-row]', '.issues-title', 'td[data-col=deadline]')
  ok(`${theme}: every seeded row is listed`, Object.keys(TITLES).filter((k) => k !== 'soon').every((k) => m[k]), m)
  ok(`${theme}: the wip row past its deadline has data-overdue and the tint ${red}`, m.over?.overdue === 'true' && m.over?.bg === red, m.over)
  for (const k of ['future', 'done', 'diss', 'none']) {
    ok(`${theme}: ${TITLES[k]}: no data-overdue, no tint`, Boolean(m[k]) && m[k].overdue === null && m[k].bg !== red, m[k])
  }
  await shot(p, `table-${theme}`)
  /* hover paints over the tint */
  const row = await p.evaluateHandle((t) => [...document.querySelectorAll('[data-test=issues-row]')].find((e) => e.querySelector('.issues-title')?.textContent.trim() === t), TITLES.over)
  const box = await row.asElement().$('td[data-col=deadline]')
  await box.hover()
  const hovered = await p.evaluate((el) => getComputedStyle(el).backgroundColor, box)
  ok(`${theme}: hover paints over the tint`, hovered !== red, { hovered, red })
  await p.mouse.move(0, 0)
  /* the row due in seconds turns red while the page stays open */
  let turned = false
  try {
    await p.waitForFunction((t) => [...document.querySelectorAll('[data-test=issues-row]')].find((e) => e.querySelector('.issues-title')?.textContent.trim() === t)?.getAttribute('data-overdue') === 'true', { timeout: 20000 }, TITLES.soon)
    turned = true
  } catch (e) { console.log(`  wait: ${e.message}`) }
  ok(`${theme}: a row whose deadline passes while the page is open turns overdue on the clock`, turned)
  await p.close()
}

async function phone(browser, theme) {
  console.log(`-- cards 412x915 ${theme}`)
  const p = watchPage(await browser.newPage(), `issues-overdue-phone-${theme}`)
  await openIssues(p, { width: 412, height: 915 }, theme)
  await p.waitForFunction((t) => [...document.querySelectorAll('[data-test=issues-card]')].some((e) => e.textContent.includes(t)), { timeout: 15000 }, TITLES.over)
  const red = await tint(p)
  const m = await marks(p, '[data-test=issues-card]', '.issues-card__title', '')
  ok(`${theme}: the overdue card has data-overdue and the tint`, m.over?.overdue === 'true' && m.over?.bg === red, m.over)
  ok(`${theme}: the done card past its deadline has neither`, Boolean(m.done) && m.done.overdue === null && m.done.bg !== red, m.done)
  ok(`${theme}: the future card has neither`, Boolean(m.future) && m.future.overdue === null && m.future.bg !== red, m.future)
  await shot(p, `cards-${theme}`)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const theme of ['light', 'dark']) {
    await desk(browser, theme)
    await phone(browser, theme)
  }
} finally {
  await browser.close()
  await server.stop?.()
}
const failed = results.filter((r) => !r.ok).length
console.log(`issues-overdue-row: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
