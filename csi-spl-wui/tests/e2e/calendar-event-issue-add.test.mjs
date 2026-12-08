// SPL-7528 (spec 097): "Add issue" in the calendar's event dialog, in a
// Bulgarian UI ("Добави дело"), on the desk dialog (1440x900) and the phone
// sheet (390x844).
//
// The report: the button looked inactive. A click with the key field empty
// did nothing at all (addIssue returned without a word), so it read as a
// dead button. Now every click answers:
//   1. empty key + click: a hint under the field says what a key looks like,
//      the field is focused and aria-invalid
//   2. a key + click: the key is listed, the hint is gone
//   3. Save stores it in issue_keys
//
// Control: on master before SPL-7528 there is no [data-test=*-issue-error]
// and the focus stays on the button, so step 1 FAILs on both screens.
//
// Run:
//   pnpm run test:e2e calendar-event-issue-add
//   BASE_URL=<generated mock bundle> SHOT_DIR=/tmp/shots pnpm run test:e2e calendar-event-issue-add
import { mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { pinClock } from './lib/clock.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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

async function shot(p, name) {
  if (!process.env.SHOT_DIR) return
  mkdirSync(process.env.SHOT_DIR, { recursive: true })
  await p.screenshot({ path: join(process.env.SHOT_DIR, `calendar-event-issue-add-${name}.png`) })
}

const ADDED = 'spool.mock.calendar-added'
const HINT_BG = 'Номерът на дело изглежда като ABC-12.'
const ADD_BG = 'Добави дело'

async function open(browser, vp) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await pinClock(p, 'Europe/Helsinki')
  const spec = vp.width < 600 ? { ...vp, hasTouch: true } : vp
  await setPageViewport(p, spec)
  await p.goto(server.base + '/bg/calendar', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate((k) => { localStorage.setItem(k, '[]'); localStorage.removeItem('spool.mock.calendar-hidden') }, ADDED)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, spec)
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
  await sleep(150)
  return { p, ctx }
}
const visible = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: 10000 }).then(() => true, () => false)
const gone = (p, sel) => p.waitForFunction((s) => !document.querySelector(s), { timeout: 10000 }, sel).then(() => true, () => false)
const stored = (p, title) => p.evaluate((k, t) => {
  try { return JSON.parse(localStorage.getItem(k) || '[]').filter((e) => e.title === t) } catch { return [] }
}, ADDED, title)

/** The three steps on one screen; `pre` is the data-test prefix of its form. */
async function addIssueSteps(p, label, pre, title) {
  const input = `[data-test=${pre}-issue-input]`
  const add = `[data-test=${pre}-issue-add]`
  const hint = `[data-test=${pre}-issue-error]`
  await p.$eval(add, (el) => el.scrollIntoView({ block: 'center' }))
  const btn = await p.$eval(add, (el) => ({ text: el.textContent.trim(), disabled: el.disabled }))
  ok(`${label}: the button reads "${ADD_BG}" and is enabled`, btn.text === ADD_BG && !btn.disabled, btn)
  await p.click(add)
  const empty = await p.evaluate((h, i) => ({
    hint: document.querySelector(h)?.textContent?.trim() || '',
    focus: document.activeElement === document.querySelector(i),
    invalid: document.querySelector(i)?.getAttribute('aria-invalid') || '',
  }), hint, input)
  ok(`${label}: an empty key + click shows the hint, focuses the field`, empty.hint === HINT_BG && empty.focus && empty.invalid === 'true', empty)
  await shot(p, `${label}-hint`)
  await p.type(input, 'spl-12')
  ok(`${label}: typing clears the hint`, !(await p.$(hint)))
  await p.click(add)
  const listed = await p.evaluate((pr) => [...document.querySelectorAll(`[data-test=${pr}-issue]`)].map((e) => e.textContent.trim()), pre)
  ok(`${label}: a key + click lists it and empties the field`, listed.join(',') === 'spl-12' && await p.$eval(input, (el) => el.value) === '', listed)
  await p.click(`[data-test=${pre}-save]`)
  ok(`${label}: Save closes the form`, await gone(p, pre === 'calendar-event' ? '[data-test=calendar-event-form]' : '[data-test=calphone-sheet]'))
  await p.waitForFunction((k, t) => {
    try { return JSON.parse(localStorage.getItem(k) || '[]').some((e) => e.title === t) } catch { return false }
  }, { timeout: 10000 }, ADDED, title).catch(() => {})
  const saved = (await stored(p, title))[0] || {}
  ok(`${label}: stored with issue_keys ["spl-12"]`, JSON.stringify(saved.issue_keys) === '["spl-12"]', saved.issue_keys)
}

const server = await startServer()
const browser = await launch()
try {
  console.log('-- 1440x900 desk dialog, bg')
  {
    const { p, ctx } = await open(browser, { width: 1440, height: 900 })
    await p.waitForFunction(() => document.querySelector('[data-test=calendar-main]')?.getAttribute('data-state') === 'ready', { timeout: NAV_TIMEOUT }).catch(() => {})
    await p.click('[data-test=calendar-new]')
    ok('desk: New opens the dialog', await visible(p, '[data-test=calendar-event-form]'))
    await p.type('[data-test=calendar-event-title]', 'SPL-7528 desk')
    await addIssueSteps(p, 'desk', 'calendar-event', 'SPL-7528 desk')
    await ctx.close()
  }
  console.log('-- 390x844 phone sheet, bg')
  {
    const { p, ctx } = await open(browser, { width: 390, height: 844 })
    await p.waitForFunction(() => document.querySelector('[data-test=calendar-phone]')?.getAttribute('data-state') === 'ready', { timeout: NAV_TIMEOUT }).catch(() => {})
    await p.click('[data-test=calendar-phone] [data-test=calphone-add]')
    ok('phone: + opens the sheet', await visible(p, '[data-test=calphone-sheet]'))
    await sleep(300)
    await p.type('[data-test=calphone-sheet-title]', 'SPL-7528 phone')
    await p.click('[data-test=calphone-sheet-more]')
    ok('phone: More shows the issue field', await visible(p, '[data-test=calphone-sheet-issue-input]'))
    await addIssueSteps(p, 'phone', 'calphone-sheet', 'SPL-7528 phone')
    await ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `calendar-event-issue-add: ${failed} FAILED` : `calendar-event-issue-add: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
