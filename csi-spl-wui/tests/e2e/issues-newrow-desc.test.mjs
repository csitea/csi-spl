// SPL-8976 (spec 135 section 12): above 820 px the new issue is the sheet's
// top row (SPL-1027); its description, with the required attribute lines
// (SPL-8203, utils/issue-attrs.ts) or the "Turn into an issue" text
// (SPL-8212), is shown and edited in that row before Create. What Create
// sends is what the row shows: once the hub's doors enforce
// issue_attrs_required, a description the person cannot see or fill would
// refuse every desktop create.
//
// Against the lde mock (no hub):
//   D1 1280x800: + opens the new row with a description editor holding the
//      `Context / Why: ` line, before anything is created
//   D2 1280x800: the text typed there is the created issue's description
//   P1 390x844 (control): the phone form keeps its own description editor
//      and has no new-row description
//
// Red control: on origin/master before SPL-8976 the new row has no
// description, so D1 and D2 FAIL ("the new row shows the description ..."
// {"shown":false}).
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-newrow-desc
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TITLE = 'Desktop row description'
const DESC = 'Context / Why: typed in the new row before Create'
const ROW_DESC = '[data-test=issues-newrow-description] [data-test=issues-detail-body]'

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
  await p.setViewport({ width, height, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  const resp = await p.goto(`${base}/issues`, { waitUntil: 'networkidle2' })
  if (!resp?.ok()) throw new Error(`goto /issues: HTTP ${resp?.status() ?? 'no response'}`)
  await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => document.querySelectorAll('[data-test=issues-row]').length > 0, { timeout: 15000 }).catch(() => {})
  await p.click('[data-test=issues-new]')
  return p
}

const rowsTitled = (title) => [...document.querySelectorAll('[data-test=issues-row]')]
  .filter((r) => r.querySelector('.issues-title')?.textContent.trim() === title).map((r) => r.getAttribute('data-key'))

const srv = await startServer()
const browser = await launch()
try {
  /* ---- D: desktop, the new row ---- */
  const p = await openNew(browser, srv.base, 1280, 800)
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  const shown = await p.waitForSelector(ROW_DESC, { visible: true, timeout: 5000 }).then(() => true, () => false)
  const tpl = shown ? await p.$eval(ROW_DESC, (el) => el.value) : ''
  const before = await p.evaluate(rowsTitled, TITLE)
  ok('D1 the new row shows the description with the `Context / Why: ` line before Create', shown && tpl.startsWith('Context / Why: ') && before.length === 0, { shown, tpl, before })

  await p.type('[data-test=issues-newrow-title]', TITLE)
  if (shown) {
    await p.$eval(ROW_DESC, (el) => { el.focus(); el.select() })
    await p.type(ROW_DESC, DESC)
  }
  await p.click('[data-test=issues-newrow] [data-test=issues-create]')
  await p.waitForFunction(rowsTitled, { timeout: 10000 }, TITLE).catch(() => {})
  const keys = await p.evaluate(rowsTitled, TITLE)
  let desc = ''
  if (keys[0]) {
    await p.click(`[data-test=issues-row][data-key="${keys[0]}"] .issues-c-key`)
    desc = await p.waitForSelector('[data-test=issues-detail-rendered]', { visible: true, timeout: 8000 })
      .then(() => p.$eval('[data-test=issues-detail-rendered]', (e) => e.textContent.replace(/\s+/g, ' ').trim()), () => '')
  }
  ok('D2 the description typed in the new row is the created issue\'s description', keys.length === 1 && desc === DESC, { keys, desc })
  await p.close()

  /* ---- P: phone control, the full-screen form is unchanged ---- */
  const m = await openNew(browser, srv.base, 390, 844)
  const phoneDesc = await m.waitForSelector('[data-test=issues-detail] [data-test=issues-detail-body]', { visible: true, timeout: 5000 })
    .then(() => m.$eval('[data-test=issues-detail] [data-test=issues-detail-body]', (el) => el.value), () => null)
  const phoneRow = await m.evaluate(() => Boolean(document.querySelector('[data-test=issues-newrow-description]')))
  ok('P1 control: the phone form keeps its description editor with the template, no new-row description', typeof phoneDesc === 'string' && phoneDesc.startsWith('Context / Why: ') && !phoneRow, { phoneDesc, phoneRow })
  await m.close()
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissues-newrow-desc: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
