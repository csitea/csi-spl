// SPL-8976 / SPL-9355 (spec 135 section 14.6, row P2-06b): the new-issue form
// - the sheet's top row above 820 px, the full screen on a phone - shows the
// description and one input per required attribute before Create, and Create
// sends each as its own field, with no `Name: value` line in the description.
//
// Against the lde mock (no hub), at 1280 and 360 px:
//   1 the description is empty and the five inputs are there, by name
//   2 @ in a field opens the people list; nothing scrolls the page sideways
//   3 an epic and a feature have no such inputs; back on an issue the text is kept
//   5 the Why is marked as required; with it empty Create is off and Enter in the
//     title sends nothing and goes to the Why
//   4 the created issue has the typed description and fields, the rest unset
//
// Red control: on origin/master before row P2-06b the form has no such input
// and the description holds the `Context / Why: ` lines.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-newrow-desc
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TITLE = 'New issue with its fields'
const DESC = 'Only the description'

const results = []
const ok = (name, pass, ev) => {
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
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function openNew(browser, base, width, height) {
  const p = await browser.newPage()
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.setViewport({ width, height, isMobile: width < 800, hasTouch: width < 800, deviceScaleFactor: 1 })
  const resp = await p.goto(`${base}/issues`, { waitUntil: 'networkidle2' })
  if (!resp?.ok()) throw new Error(`goto /issues: HTTP ${resp?.status() ?? 'no response'}`)
  await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => document.querySelectorAll('[data-test=issues-row]').length > 0, { timeout: 15000 }).catch(() => {})
  await p.click('[data-test=issues-new]')
  return p
}

const rowsTitled = (title) => [...document.querySelectorAll('[data-test=issues-row]')]
  .filter((r) => r.querySelector('.issues-title')?.textContent.trim() === title).map((r) => r.getAttribute('data-key'))

const NAMES = ['Context / Why', 'Scope & Non-Goals', 'Acceptance Criteria', 'Traceability anchor', 'Type']
const formOf = () => ({
  names: [...document.querySelectorAll('[data-test^=issues-new-attr_]')].filter((e) => e.getClientRects().length).map((e) => e.labels[0]?.textContent.trim()),
  desc: document.querySelector('[data-test=issues-detail-body]')?.value,
  context: document.querySelector('[data-test=issues-new-attr_context]')?.value,
  xScroll: document.documentElement.scrollWidth > window.innerWidth,
})

async function formCase(browser, base, width, height) {
  const phone = width < 800
  const p = await openNew(browser, base, width, height)
  await p.waitForSelector('[data-test=issues-detail-body]', { visible: true, timeout: 8000 })
  const f = await p.evaluate(formOf)
  ok(`1 ${width}: an empty description and the five inputs, by name`, f.desc === '' && f.names.join() === NAMES.join(), f)
  const titleBox = phone ? '[data-test=issues-detail-title]' : '[data-test=issues-newrow-title]'
  await p.type(titleBox, TITLE)
  if (!phone) await p.keyboard.press('Enter')
  await p.waitForNetworkIdle({ idleTime: 200 })
  const why = await p.evaluate(() => {
    const el = document.querySelector('[data-test=issues-new-attr_context]')
    return { marked: [...document.querySelectorAll('[data-test^=issues-new-attr_]')].filter((e) => e.required && getComputedStyle(e.labels[0], '::after').content.includes('*')).map((e) => e.dataset.test),
      off: document.querySelector('[data-test=issues-create]')?.disabled, focused: document.activeElement === el }
  })
  ok(`5 ${width}: the Why is marked, an empty one is not sent`, why.marked.join() === 'issues-new-attr_context' && why.off && (phone || why.focused)
    && (await p.evaluate(rowsTitled, TITLE)).length === 0, why)
  if (f.names.length) {
    await p.type('[data-test=issues-new-attr_scope]', 'ask @')
    const list = await p.waitForSelector('[data-test=mention-list]', { visible: true, timeout: 5000 }).then(() => true, () => false)
    await p.keyboard.press('Enter')
    const scope = await p.$eval('[data-test=issues-new-attr_scope]', (e) => e.value)
    ok(`2 ${width}: @ in a field picks a person, no sideways scroll`, list && /^ask @\S/.test(scope) && !f.xScroll, { list, scope, xScroll: f.xScroll })
    await p.type('[data-test=issues-new-attr_context]', 'typed why')
    await p.select('[data-test=issues-new-attr_type]', 'Bug')
    const seen = []
    for (let i = 0; i < 3; i++) {
      await p.click('[data-test=issues-kind]')
      await p.waitForNetworkIdle({ idleTime: 200 })
      seen.push(await p.evaluate(formOf))
    }
    ok(`3 ${width}: none on an epic or a feature; back on an issue the text is kept`, seen.map((s) => s.names.length).join() === '0,0,5' && seen[2].context === 'typed why', seen)
  }
  await p.$eval('[data-test=issues-detail-body]', (el) => { el.focus(); el.select() })
  await p.type('[data-test=issues-detail-body]', DESC)
  await p.click('[data-test=issues-create]')
  if (!phone) {
    await p.waitForFunction((t) => [...document.querySelectorAll('[data-test=issues-row] .issues-title')].some((e) => e.textContent.trim() === t), { timeout: 10000 }, TITLE)
    await p.click(`[data-test=issues-row][data-key="${(await p.evaluate(rowsTitled, TITLE))[0]}"] .issues-c-key`)
  }
  await p.waitForSelector('[data-test=issues-fields]', { timeout: 10000 })
  const made = await p.evaluate(() => ({
    desc: document.querySelector('[data-test=issues-detail-rendered]').textContent.trim(),
    fields: [...document.querySelectorAll('[data-test=issues-fields] [data-field^=attr_] dd')].map((e) => e.textContent.trim()),
  }))
  ok(`4 ${width}: the created issue has the typed description and fields, the rest unset`, made.desc === DESC && made.fields[0] === 'typed why'
    && made.fields[1].startsWith('ask @') && made.fields.slice(2).join() === 'To be defined,To be defined,Bug', made)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await formCase(browser, srv.base, 1280, 800)
  await formCase(browser, srv.base, 360, 780)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissues-newrow-desc: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
