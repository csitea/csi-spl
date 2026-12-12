// Spec 182 v0.18 (SPL-7654; owner HUM-10, t1 10cc6d04 msgs 29cd2d38, a4aa81ae,
// 1fdd5076, 25a79506 poll 43e23c20 A): silent discussion loops and the
// last-runs view, verified in Chrome on the mock at desktop (1440x900) and
// phone (390x844, touch):
//
//   1  desktop 1440x900: Add loop shows "Silent: post only when a run fails"
//      checkbox next to "Only on working days" (off by default); checking it
//      and saving shows the Silent badge and Last runs icon button on the row
//   2  desktop: clicking Last runs opens the last-runs view showing empty state
//      first, then populated ok + failed (shown in topic) + no_reply runs with
//      expandable prompt and reply details; Back returns to the list
//   3  desktop: editing the silent loop to uncheck Silent removes the Silent
//      badge and Last runs button
//   4  phone 390x844 (isMobile + hasTouch): silent checkbox >= 44 px tall,
//      no horizontal scroll; Last runs icon button >= 44x44 px; Last runs
//      view fits 390 px with no x-scroll and Back >= 44 px tall
//
// Run:
//   node tests/e2e/topic-loops-silent.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/topic-loops-silent.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const LIVE_MSG = '11111111-1111-4111-8111-111111111111'
const CLAIMS = { hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }
const TAP = 44

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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
    } catch { /* try next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const text = (p, sel) => p.evaluate((sel) => document.querySelector(sel)?.textContent?.trim() ?? null, sel)
const rect = (p, sel) => p.evaluate((sel) => {
  const r = document.querySelector(sel)?.getBoundingClientRect()
  return r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null
}, sel)
const xScroll = (p) => p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth
  || [...document.querySelectorAll('[data-testid=ui-dialog-body]')].some((b) => b.scrollWidth > b.clientWidth + 1))

const SEEDED_RUNS = {
  '*': [
    {
      run_id: '11111111-1111-4111-8111-111111111112',
      agent_id: 'CLE-07',
      prompt_msg_id: '22222222-2222-4222-8222-222222222222',
      reply_msg_id: '33333333-3333-4333-8333-333333333332',
      started_at: '2026-12-10T11:30:00Z',
      finished_at: '2026-12-10T11:30:12Z',
      outcome: 'failed',
      shown: true,
      prompt_text: 'Keep-alive check every 30 min',
      reply_text: 'Error 503 from upstream API',
    },
    {
      run_id: '11111111-1111-4111-8111-111111111111',
      agent_id: 'CLE-07',
      prompt_msg_id: '22222222-2222-4222-8222-222222222221',
      reply_msg_id: '33333333-3333-4333-8333-333333333331',
      started_at: '2026-12-10T11:00:00Z',
      finished_at: '2026-12-10T11:00:05Z',
      outcome: 'ok',
      shown: false,
      prompt_text: 'Keep-alive check every 30 min',
      reply_text: 'Status 200 OK',
    },
    {
      run_id: '11111111-1111-4111-8111-111111111110',
      agent_id: '',
      started_at: '2026-12-10T10:30:00Z',
      finished_at: '2026-12-10T10:30:00Z',
      outcome: 'no_target',
      shown: false,
      prompt_text: 'Keep-alive check every 30 min',
      reply_text: '',
    },
  ],
}

const srv = await startServer()
const browser = await launch()
try {
  /* ---- Desktop 1440x900 -------------------------------------------------- */
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((claims) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', 'everyone')
      localStorage.setItem('spool.mock.role', 'developer')
    } catch { /* about:blank */ }
  }, CLAIMS)
  await p.goto(`${srv.base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV })
  await sleep(600)

  const cardId = await p.evaluate(async () => {
    const app = document.querySelector('#__nuxt').__vue_app__
    const ch = app.config.globalProperties.$pinia._s.get('channel')
    await ch.createChannel('spl-7654-silent')
    await app.config.globalProperties.$router.push('/channel/spl-7654-silent')
    await new Promise((r) => setTimeout(r, 500))
    const one = await ch.send('SPL-7654 silent loops topic', undefined, undefined, undefined, 1)
    return one.msg_id
  })
  const midCard = `.spool-main article.msg[data-msg-id="${cardId}"]`
  await p.waitForSelector(midCard, { timeout: 10000 })
  await sleep(400)

  for (let i = 0; i < 3; i++) {
    await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), midCard)
    await sleep(300)
    await p.evaluate(() => document.querySelector('[data-testid=msg-menu-topic-loops]')?.click())
    try {
      await p.waitForSelector('[data-testid=topic-loops-add]:not([disabled])', { timeout: 5000 })
      break
    } catch { /* retry */ }
  }

  await p.click('[data-testid=topic-loops-add]')
  await p.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })
  await p.evaluate(() => document.querySelector('[data-testid=topic-loops-trigger-every_n_minutes]')?.click())
  await sleep(150)

  const chk = await p.evaluate(() => {
    const s = document.querySelector('[data-testid=topic-loops-silent]')
    const w = document.querySelector('[data-testid=topic-loops-workdays]')
    const sr = s?.closest('label')?.getBoundingClientRect()
    const wr = w?.closest('label')?.getBoundingClientRect()
    return s && w ? { checked: s.checked, label: s.closest('label')?.textContent?.trim(), near: Math.abs(wr.top - sr.bottom) <= 24 } : null
  })
  ok('1 desktop: Silent checkbox is unchecked by default and sits right next to workdays',
    chk && chk.checked === false && chk.label === 'Silent: post only when a run fails' && chk.near, chk)

  await p.click('[data-testid=topic-loops-silent]')
  await p.type('[data-testid=topic-loops-prompt]', 'Keep-alive check every 30 min')
  await p.click('[data-testid=topic-loops-save]')
  await p.waitForSelector('[data-testid=topic-loops-row-silent]', { timeout: 5000 })
  ok('1 desktop: saved silent loop shows Silent badge and Last runs button',
    (await text(p, '[data-testid=topic-loops-row-silent]')) === 'Silent' && Boolean(await rect(p, '[data-testid=topic-loops-runs]')))

  // Empty last-runs state
  await p.click('[data-testid=topic-loops-runs]')
  await p.waitForSelector('[data-testid=topic-loops-runs-empty]', { timeout: 5000 })
  ok('2 desktop: Last runs view shows empty state when no runs yet', (await text(p, '[data-testid=topic-loops-runs-empty]')) === 'No silent runs yet.')
  await p.click('[data-testid=topic-loops-runs-back]')
  await p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })

  // Seed ok + failed runs and inspect Last runs
  await p.evaluate((runs) => localStorage.setItem('spool.mock.loop-runs', JSON.stringify(runs)), SEEDED_RUNS)
  await p.click('[data-testid=topic-loops-runs]')
  await p.waitForSelector('[data-testid=topic-loops-run-row]', { timeout: 5000 })
  const runSummary = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-run-row]')].map((li) => ({
    outcome: li.dataset.outcome,
    label: li.querySelector('[data-testid=topic-loops-run-outcome]')?.textContent?.trim(),
    shown: Boolean(li.querySelector('[data-testid=topic-loops-run-shown]')),
  })))
  ok('2 desktop: Last runs lists failed (shown), ok (hidden), and no_target runs with outcomes',
    runSummary.length === 3 && runSummary[0].outcome === 'failed' && runSummary[0].shown && runSummary[1].outcome === 'ok' && !runSummary[1].shown && runSummary[2].outcome === 'no_target' && runSummary[2].label === 'No seat online', runSummary)

  // Expand first run details
  await p.click('[data-testid=topic-loops-run-details] summary')
  await sleep(100)
  const replyText = await text(p, '[data-testid=topic-loops-run-reply]')
  ok('2 desktop: expanding details shows the seat reply text', replyText === 'Error 503 from upstream API', replyText)
  await p.click('[data-testid=topic-loops-runs-back]')
  await p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })

  // Toggle silent off via Edit
  await p.click('[data-testid=topic-loops-edit]')
  await p.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })
  const editChecked = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-silent]')?.checked)
  ok('3 desktop: Edit opens with Silent checked', editChecked === true, editChecked)
  await p.click('[data-testid=topic-loops-silent]')
  await p.click('[data-testid=topic-loops-save]')
  await p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })
  await sleep(200)
  ok('3 desktop: turning Silent off removes Silent badge and Last runs button',
    !(await rect(p, '[data-testid=topic-loops-row-silent]')) && !(await rect(p, '[data-testid=topic-loops-runs]')))

  /* ---- Phone 390x844 (touch) -------------------------------------------- */
  const m = await browser.newPage()
  m.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await m.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await m.evaluateOnNewDocument((claims, runs) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', 'everyone')
      localStorage.setItem('spool.mock.role', 'developer')
      localStorage.setItem('spool.mock.loop-runs', JSON.stringify(runs))
    } catch { /* about:blank */ }
  }, CLAIMS, SEEDED_RUNS)
  await m.goto(`${srv.base}/`, { waitUntil: 'load', timeout: NAV })
  await m.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await m.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, '/lobby')
  /* a phone opens Discussion loops… from the topic card's long-press sheet
     (SPL-7643 removed the topic-header button), as topic-loops-phone does */
  const CARD = `.spool-main article.msg[data-msg-id="${LIVE_MSG}"]`
  const MENU_LOOPS = '[data-testid=msg-menu] [data-testid=msg-menu-topic-loops]'
  await m.waitForSelector(CARD, { timeout: 15000 })
  await sleep(300)
  const pt = await m.evaluate((sel) => {
    const row = document.querySelector(sel)
    row.scrollIntoView({ block: 'center' })
    const r = row.getBoundingClientRect()
    const meta = row.querySelector('.msg-meta')?.getBoundingClientRect()
    return { x: Math.round(r.left + r.width / 2), y: Math.round(meta ? meta.top + meta.height / 2 : r.top + Math.min(r.height / 2, 40)) }
  }, CARD)
  await m.touchscreen.touchStart(pt.x, pt.y)
  await sleep(750)
  await m.touchscreen.touchEnd()
  await m.waitForSelector(MENU_LOOPS, { timeout: 6000 })
  await sleep(400) /* the sheet's slide-up animation */
  const mp = await m.evaluate((sel) => {
    const r = document.querySelector(sel).getBoundingClientRect()
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 }
  }, MENU_LOOPS)
  await m.touchscreen.tap(mp.x, mp.y)
  await m.waitForSelector('[data-testid=topic-loops-add]:not([disabled])', { timeout: 8000 })
  await m.click('[data-testid=topic-loops-add]')
  await m.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })

  const pSilent = await rect(m, '.topic-loops__silent')
  ok('4 phone 390x844: Silent checkbox label is >= 44 px tall with no x-scroll',
    pSilent && pSilent.height >= TAP - 0.5 && !(await xScroll(m)), pSilent)

  await m.evaluate(() => document.querySelector('[data-testid=topic-loops-trigger-every_hour]')?.click())
  await m.click('[data-testid=topic-loops-silent]')
  await m.type('[data-testid=topic-loops-prompt]', 'Phone silent check')
  await m.click('[data-testid=topic-loops-save]')
  await m.waitForSelector('[data-testid=topic-loops-runs]', { timeout: 5000 })
  const pRunsBtn = await rect(m, '[data-testid=topic-loops-runs]')
  ok('4 phone 390x844: Last runs icon button is >= 44x44 px',
    pRunsBtn && pRunsBtn.width >= TAP - 0.5 && pRunsBtn.height >= TAP - 0.5, pRunsBtn)

  await m.click('[data-testid=topic-loops-runs]')
  await m.waitForSelector('[data-testid=topic-loops-run-row]', { timeout: 5000 })
  const pBack = await rect(m, '[data-testid=topic-loops-runs-back]')
  ok('4 phone 390x844: Last runs view fits 390 px (no x-scroll) and Back >= 44 px tall',
    pBack && pBack.height >= TAP - 0.5 && !(await xScroll(m)), pBack)

  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
