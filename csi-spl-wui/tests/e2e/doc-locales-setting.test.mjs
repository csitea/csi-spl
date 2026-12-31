// The document languages of a workspace (spec 202 row W2, SPL-7156): Tenant
// settings -> General in a REAL browser, against the mock bundle
// (tenant-settings-mock.mjs keeps doc_locales under the hub's rules).
//
//   1  every interface language is listed under its own name, none turned on
//   2  Space on Suomi sends doc_locales ["fi"], keeps the focus and the unsaved name, and is kept
//   3  the next one sends the whole list; off again takes one out
//   4  a refused PATCH puts the box back and says so
//   5  an older hub that sends no doc_locales: no list, the rest of the page is there
//   6  a member who may not change the settings: the no-access line, no control, no refused read
//   7  390 px, light and dark, and right to left: no sideways scroll, rows 44 px or taller
//
// Plant the defect and watch step 2 go red (the key is never pressed):
//   PROVE_RED=no-press node tests/e2e/doc-locales-setting.test.mjs
// SHOTS=<dir> keeps a picture at 1440 and 390 px, light and dark.
//
// Run: BASE_URL=<generated mock bundle> pnpm run test:e2e doc-locales-setting
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const BLOCK = '[data-test=tenant-doc-locales]'
const NAME = '[data-test=tenant-general-name]'
const box = (code) => `[data-test=tenant-doc-locale-${code}]`
const ticked = (p) => p.$$eval(`${BLOCK} input:checked`, (els) => els.map((e) => e.dataset.test.slice(-2)).join())
const sent = (p) => p.evaluate(() => JSON.stringify(globalThis.SPOOL_MOCK_DOC_LOCALES))
const idle = (p) => p.waitForSelector(`${BLOCK}[aria-busy=false]`, { timeout: 5000 })

const puppeteer = await import(pathToFileURL(createRequire(import.meta.url).resolve(process.env.PUPPETEER_CORE || 'puppeteer-core')).href)
const server = await startServer()
const browser = await (puppeteer.default ?? puppeteer).launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
})

/** General in a fresh context, with these localStorage entries */
async function open({ width = 1440, height = 900, store = {}, prefix = '', wait = BLOCK } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e?.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, { 'spool.mock.session': JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }), ...store })
  const vp = { width, height, isMobile: width < 800, hasTouch: width < 800 }
  await setPageViewport(p, vp)
  await p.goto(`${server.base}${prefix}/tenant-settings/general`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector(wait, { visible: true, timeout: NAV_TIMEOUT })
  return p
}

try {
  const p = await open()
  const names = await p.$$eval(`${BLOCK} label`, (els) => els.map((e) => e.textContent.trim()))
  ok('1 the 19 languages are listed by name, none turned on', names.length === 19 && names.includes('Suomi') && names.includes('Български') && await ticked(p) === '', names.length)

  await p.type(NAME, ' X')
  const typed = await p.$eval(NAME, (e) => e.value)
  await p.focus(box('fi'))
  if (process.env.PROVE_RED !== 'no-press') await p.keyboard.press('Space')
  const said = await p.waitForSelector('[data-test=tenant-doc-locales-notice]', { visible: true, timeout: 5000 }).then(() => true, () => false)
  const after = { sent: await sent(p), focus: await p.evaluate(() => document.activeElement?.dataset.test), name: await p.$eval(NAME, (e) => e.value) }
  ok('2 Space on Suomi sends ["fi"]; the focus and the unsaved name stay', said && after.sent === '["fi"]' && after.focus === 'tenant-doc-locale-fi' && after.name === typed, after)
  await p.click('[data-test=tenant-settings-nav-hours]')
  await p.waitForSelector(BLOCK, { hidden: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-general]')
  await p.waitForSelector(BLOCK, { visible: true, timeout: 10000 })
  ok('2 it is still on when the page is opened again', await ticked(p) === 'fi', await ticked(p))

  await p.click(box('sv'))
  await idle(p)
  const two = await sent(p)
  await p.click(box('fi'))
  await idle(p)
  ok('3 the whole list is sent, on and off', two === '["fi","sv"]' && await sent(p) === '["sv"]' && await ticked(p) === 'sv', { two, one: await sent(p) })

  await p.evaluate(() => localStorage.setItem('spool.mock.doc_locales', 'refused'))
  await p.click(box('bg'))
  const why = await p.waitForSelector('[data-test=tenant-doc-locales-error]', { visible: true, timeout: 5000 }).then((e) => e.evaluate((x) => x.textContent), () => '')
  ok('4 a refused change goes back and says so', why === 'Your role does not allow this.' && await ticked(p) === 'sv', { why, ticked: await ticked(p) })
  ok('no page errors', p.errors.length === 0, p.errors)

  const old = await open({ store: { 'spool.mock.doc_locales': 'absent' }, wait: NAME })
  ok('5 an older hub: no list, the form is there', !(await old.$(BLOCK)) && old.errors.length === 0, old.errors)

  const me = JSON.stringify({ role: 'developer', permissions: ['topics.read', 'docs.read', 'docs.write'] })
  const m = await open({ store: { 'spool.mock.me': me }, wait: '[data-test=tenant-section-forbidden], ' + BLOCK })
  const reads = await m.evaluate(() => globalThis.SPOOL_MOCK_403 || [])
  ok('6 a member without the right gets the no-access line, no control and no refused read', Boolean(await m.$('[data-test=tenant-section-forbidden]')) && !(await m.$(`${BLOCK} input`)) && reads.length === 0, reads)

  for (const [width, theme, prefix] of [[1440, 'light', ''], [1440, 'dark', ''], [390, 'light', ''], [390, 'dark', ''], [390, 'light', '/he']]) {
    const g = await open({ width, height: 844, prefix, store: { 'spool-theme': theme } })
    await g.click(box('fi'))
    await idle(g)
    await g.$eval(BLOCK, (e) => e.scrollIntoView({ block: 'center' }))
    const fit = await g.$eval(BLOCK, (e) => ({
      doc: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      wide: [...e.querySelectorAll('*')].filter((x) => x.scrollWidth > x.clientWidth + 1 && x.clientWidth > 0 && x.tagName !== 'INPUT').length,
      row: Math.min(...[...e.querySelectorAll('label')].map((x) => x.getBoundingClientRect().height)),
      dir: getComputedStyle(e).direction,
    }))
    ok(`7 ${width} px ${theme}${prefix}: fits`, fit.doc <= 1 && fit.wide === 0 && fit.row >= 44 && fit.dir === (prefix ? 'rtl' : 'ltr'), fit)
    if (process.env.SHOTS) await g.screenshot({ path: `${process.env.SHOTS}/doc-locales-${width}-${theme}${prefix.replace('/', '-')}.png` })
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(`\ndoc-locales-setting: ${results.length - failed}/${results.length} passed`)
if (failed) process.exit(1)
