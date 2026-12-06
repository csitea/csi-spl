// spec 089 T009 (AC-08) tested the Calendar's first phone layout here: the
// year strip as a sheet behind a header button, the main view's Day view
// and its Week list. spec 106 T011 retired that layout; a phone (<= 820 px)
// now gets CalendarPhone for everyone, tested by:
//   calendar-phone-shell.test.mjs  the shell, H1..H8, FR-011 (1440 unchanged),
//                                  and a fresh browser at 390 gets it (T011)
//   calendar-phone-month.test.mjs  Month (T005)
//   calendar-phone-week.test.mjs   Week (T006)
//   calendar-phone-day.test.mjs    Day, hold-drag (T007)
//   calendar-phone-sheet.test.mjs  the add / edit sheet (T008)
//   calendar-phone-peek.test.mjs   peek, delete, Undo (T009)
//   calendar-phone-jump.test.mjs   month picker, search (T010)
//
// This file now holds spec 107 v1.2 T011 on a phone (owner R8..R11, t1
// a28dc5c9): at 360x780 and 390x844, dark and light, font levels 1, 3, 5:
//   line    Day on this week's Monday shows one Working hours line with the
//           mock's GET /v1/me/hours total (3:05); a weekend day without
//           hours shows none
//   sheet   a tap opens the phone's entry sheet of type Working hours: the
//           day's discussion first as a link to its topic, the meeting and
//           "other", the total, no event Save
//   panel   the header menu's Hours opens the hours tabs as a sheet, Monday
//           listed with its total
//   phone   nothing scrolls sideways; the line, the menu item and the panel's
//           days are >= 44 px tall
// Control: before T011 there is no [data-test=calendar-hours-line] and the
// menu holds nothing, so every check FAILs.
//
// Run:
//   BASE_URL=<generated mock bundle> SHOT_DIR=/var/tmp/shots pnpm run test:e2e calendar-phone
import { mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { E2E_TODAY, pinClock } from './lib/clock.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { calAddDays, calWeekStart } from '../../src/utils/calendar-year.mjs'
import { HOURS_BIZ_OWNER, HOURS_MEMBER, driveHoursTeam, hoursFrozenDay } from './lib/hours-team.mjs'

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
  await p.screenshot({ path: join(process.env.SHOT_DIR, `calendar-phone-hours-${name}.png`) })
}

const ROOT = '[data-test=calendar-phone]'
const PAGE = `${ROOT} [data-test=calphone-page][data-dir="0"]`
const today = E2E_TODAY
const mon = calWeekStart(today)
const sat = calAddDays(mon, 5)

async function open(browser, vp, { theme, level, day, me }) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await pinClock(p)
  await p.evaluateOnNewDocument((s) => {
    try {
      localStorage.setItem('spool-theme', s.theme)
      localStorage.setItem('spool-font-size', String(s.level))
      localStorage.setItem('spool-calendar-phone-view', 'day')
      if (s.me) localStorage.setItem('spool.mock.me', JSON.stringify(s.me))
    } catch { /* about:blank */ }
  }, { theme, level, me: me || null })
  const spec = { ...vp, hasTouch: true }
  await setPageViewport(p, spec)
  await p.goto(server.base + '/calendar?d=' + day, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, spec)
  await p.waitForSelector(`${PAGE} [data-test=calphone-day][data-day="${day}"]`, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  await sleep(300)
  return { p, ctx }
}

const lineOf = (p, day) => p.$eval(`${PAGE} [data-test=calendar-hours-line][data-day="${day}"]`, (el) => {
  const b = el.getBoundingClientRect()
  return { total: el.getAttribute('data-total'), text: el.textContent.replace(/\s+/g, ' ').trim(), h: Math.round(b.height) }
}).catch(() => null)
const sideways = (p) => p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1 && document.scrollingElement.scrollLeft === 0)

const server = await startServer()
const browser = await launch()
const RUNS = [
  { vp: { width: 390, height: 844 }, theme: 'dark', level: 3 },
  { vp: { width: 390, height: 844 }, theme: 'light', level: 5 },
  { vp: { width: 360, height: 780 }, theme: 'dark', level: 1 },
  { vp: { width: 360, height: 780 }, theme: 'light', level: 5 },
]

try {
  for (const run of RUNS) {
    const w = `${run.vp.width} ${run.theme} L${run.level}`
    const { p, ctx } = await open(browser, run.vp, { ...run, day: mon })

    /* line: Monday's Working hours line with the day's total */
    await p.waitForFunction((s, d) => document.querySelector(`${s} [data-test=calendar-hours-line][data-day="${d}"]`)?.getAttribute('data-total') === '185', { timeout: 10000 }, PAGE, mon).catch(() => {})
    const line = await lineOf(p, mon)
    ok(`line ${w}: Monday shows Working hours 3:05`, Boolean(line && line.total === '185' && line.text.includes('Working hours') && line.text.includes('3:05')), line)
    ok(`phone ${w}: the line is >= 44 px tall`, Boolean(line && line.h >= 44), line?.h)
    ok(`phone ${w}: no sideways scroll`, await sideways(p))
    await shot(p, `${run.vp.width}-${run.theme}-L${run.level}-day`)

    /* sheet: the entry of type Working hours */
    await p.tap(`${PAGE} [data-test=calendar-hours-line][data-day="${mon}"]`).catch(() => p.click(`${PAGE} [data-test=calendar-hours-line][data-day="${mon}"]`))
    const body = await p.waitForSelector('[data-test=calphone-sheet][data-mode=hours] [data-test=hours-day-row]', { visible: true, timeout: 10000 }).catch(() => null)
    ok(`sheet ${w}: a tap opens the entry sheet of type Working hours`, Boolean(body))
    const sheet = await p.evaluate(() => {
      const s = document.querySelector('[data-test=calphone-sheet][data-mode=hours]')
      return {
        type: s?.querySelector('[data-test=calphone-sheet-body]')?.getAttribute('data-type') || '',
        rows: [...(s?.querySelectorAll('[data-test=hours-day-row]') || [])].map((r) => r.getAttribute('data-kind')),
        link: s?.querySelector('[data-test=hours-day-link]')?.getAttribute('href') || '',
        total: s?.querySelector('[data-test=hours-day-total] strong')?.textContent?.trim() || '',
        save: Boolean(s?.querySelector('[data-test=calphone-sheet-save]')),
        short: [...(s?.querySelectorAll('[data-test=hours-day-row]') || [])].filter((r) => r.getBoundingClientRect().height < 44).length,
      }
    })
    ok(`sheet ${w}: the discussion first as a link, then meeting and other; total 3:05; no Save`, sheet.type === 'working_hours' && sheet.rows.join() === 'topic,meeting,other' && sheet.link.endsWith('/m/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb') /* SPL-7357: split view via /m/ */ && sheet.total === '3:05' && !sheet.save, sheet)
    ok(`phone ${w}: every row in the sheet is >= 44 px tall`, sheet.short === 0, sheet.short)
    ok(`phone ${w}: no sideways scroll with the sheet open`, await sideways(p))
    await shot(p, `${run.vp.width}-${run.theme}-L${run.level}-sheet`)
    /* the sheet slides up (calsheet-up): a tap on Cancel mid-slide lands below
       the moving button on a loaded runner, the sheet stays open over the
       header and the menu tap below misses (wf 10 run 38021028676) */
    await p.waitForFunction(() => { const s = document.querySelector('[data-test=calphone-sheet]'); return s && s.getAnimations({ subtree: true }).every((a) => a.playState !== 'running') }, { timeout: 5000 }).catch(() => {})
    await p.click('[data-test=calphone-sheet-cancel]')
    await p.waitForFunction(() => !document.querySelector('[data-test=calphone-sheet]'), { timeout: 5000 }).catch(() => {})

    /* panel: the menu's Hours, the hours tabs as a sheet */
    await p.click(`${ROOT} [data-test=calphone-menu]`)
    const item = await p.waitForSelector('[data-test=calphone-menu-hours]', { visible: true, timeout: 5000 }).catch(() => null)
    const itemH = item ? await item.evaluate((el) => Math.round(el.getBoundingClientRect().height)) : 0
    ok(`panel ${w}: the calendar menu offers Hours (>= 44 px)`, Boolean(item) && itemH >= 44, itemH)
    if (item) await item.click()
    await p.waitForSelector('[data-test=calphone-hours-sheet] [data-test=hours-panel-day]', { visible: true, timeout: 10000 }).catch(() => null)
    const pdays = await p.$$eval('[data-test=calphone-hours-sheet] [data-test=hours-panel-day]', (els) => els.map((e) => ({ day: e.getAttribute('data-day'), total: e.getAttribute('data-total'), h: Math.round(e.getBoundingClientRect().height) })))
    ok(`panel ${w}: the hours sheet lists Monday with its total`, pdays.some((d) => d.day === mon && d.total === '185'), pdays)
    ok(`phone ${w}: the panel's days are >= 44 px tall`, pdays.length > 0 && pdays.every((d) => d.h >= 44), pdays.map((d) => d.h))
    ok(`phone ${w}: no sideways scroll with the hours sheet`, await sideways(p))
    await shot(p, `${run.vp.width}-${run.theme}-L${run.level}-panel`)
    await ctx.close()
  }

  /* spec 107 v1.2 T013 + T014 on a phone (owner R9, R10; spec 5.2): last
     week's Monday (every day closed). The common case is 2 taps from the
     calendar: the line, then [Approve N days]; Approve week is the sheet's
     sticky bottom button; the stepper, + Add and the 1440 refusal fit 390 px
     with 44 px controls. CONTROL: before T013 / T014 the sheet is read only
     (no hours-approve-open, no stepper), so these FAIL. */
  for (const run of [RUNS[0], RUNS[3]]) {
    const w = `${run.vp.width} ${run.theme} L${run.level}`
    const lastMon = calAddDays(mon, -7)
    const { p, ctx } = await open(browser, run.vp, { ...run, day: lastMon })
    const SH = '[data-test=calphone-sheet][data-mode=hours]'
    await p.waitForFunction((s, d) => document.querySelector(`${s} [data-test=calendar-hours-line][data-day="${d}"]`)?.getAttribute('data-total') === '185', { timeout: 10000 }, PAGE, lastMon).catch(() => {})
    await p.tap(`${PAGE} [data-test=calendar-hours-line][data-day="${lastMon}"]`).catch(() => p.click(`${PAGE} [data-test=calendar-hours-line][data-day="${lastMon}"]`))
    await p.waitForSelector(`${SH} [data-test=hours-day-row]`, { visible: true, timeout: 10000 }).catch(() => null)
    /* the sheet slides up (calsheet-up): measure and tap once it rests */
    await p.waitForFunction(() => { const s = document.querySelector('[data-test=calphone-sheet]'); return s && s.getAnimations({ subtree: true }).every((a) => a.playState !== 'running') }, { timeout: 5000 }).catch(() => {})
    const wk =await p.$eval(`${SH} [data-test=hours-approve-week]`, (el) => {
      const b = el.getBoundingClientRect()
      return { bottom: Math.round(b.bottom), h: Math.round(b.height), vh: window.innerHeight, sticky: getComputedStyle(el.parentElement).position }
    }).catch(() => null)
    ok(`mine ${w}: Approve week is the sheet's sticky bottom button, in view`, Boolean(wk) && wk.sticky === 'sticky' && wk.bottom <= wk.vh && wk.h >= 44, wk)
    await p.tap(`${SH} [data-test=hours-approve-open]`).catch(() => p.click(`${SH} [data-test=hours-approve-open]`))
    await p.waitForFunction((s) => document.querySelector(`${s} [data-test=hours-day-banner]`)?.getAttribute('data-open') === '0', { timeout: 8000 }, SH).catch(() => {})
    const states = await p.$$eval(`${SH} [data-test=hours-day-row]`, (els) => els.map((e) => e.getAttribute('data-row-state')))
    ok(`mine ${w}: 2 taps from the calendar approve the closed days`, states.length === 3 && states.every((s) => s === 'approved'), states)
    const small = await p.$$eval(`${SH} [data-test=hours-row-min], ${SH} [data-test=hours-row-plus], ${SH} [data-test=hours-row-reject], ${SH} [data-test=hours-add]`, (els) => els.map((e) => Math.round(e.getBoundingClientRect().height)).filter((h) => h < 44))
    ok(`mine ${w}: the row controls are >= 44 px`, small.length === 0, small)
    const topic = 't:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
    await p.click(`${SH} [data-test=hours-day-row][data-target="${topic}"] [data-test=hours-row-min]`)
    await p.click(`${SH} [data-test=hours-stepper-minus]`)
    await p.click(`${SH} [data-test=hours-stepper-save]`)
    ok(`mine ${w}: the stepper edits in place (1:50 - 0:15 = 1:35)`, await p.waitForFunction((s, tg) => document.querySelector(`${s} [data-test=hours-day-row][data-target="${tg}"]`)?.getAttribute('data-minutes') === '95', { timeout: 8000 }, SH, topic).then(() => true, () => false))
    await p.click(`${SH} [data-test=hours-day-row][data-target="${topic}"] [data-test=hours-row-min]`)
    await p.$eval(`${SH} [data-test=hours-stepper-input]`, (el) => { el.value = '' })
    await p.type(`${SH} [data-test=hours-stepper-input]`, '1440')
    await p.click(`${SH} [data-test=hours-stepper-save]`)
    const err = await p.waitForSelector(`${SH} [data-test=hours-day-error]`, { visible: true, timeout: 8000 }).then((el) => el.evaluate((e) => e.textContent.trim())).catch(() => '')
    ok(`mine ${w}: the 1440-minute refusal is shown`, err.includes('1440'), err)
    await p.click(`${SH} [data-test=hours-add]`)
    const pick = await p.waitForSelector(`${SH} [data-test=hours-picker-row]`, { visible: true, timeout: 10000 }).catch(() => null)
    ok(`mine ${w}: + Add opens the target picker in the sheet`, Boolean(pick))
    if (pick) {
      /* the list re-renders once topics and issues load: click by selector */
      await sleep(600)
      /* centred: at the scroller's bottom edge the sticky Approve week covers it */
      const target = await p.$eval(`${SH} [data-test=hours-picker-row]`, (el) => { el.scrollIntoView({ block: 'center' }); return el.getAttribute('data-target') })
      await p.click(`${SH} [data-test=hours-picker-row][data-target="${target}"]`)
      await p.waitForSelector(`${SH} [data-test=hours-add-save]`, { visible: true, timeout: 5000 }).catch(() => null)
      await p.click(`${SH} [data-test=hours-add-save]`)
      ok(`mine ${w}: + Add books 0:30`, await p.waitForFunction((s, tg) => Boolean(document.querySelector(`${s} [data-test=hours-day-row][data-target="${tg}"]`)), { timeout: 8000 }, SH, target).then(() => true, () => false), target)
    }
    ok(`mine ${w}: no sideways scroll`, await sideways(p))
    await shot(p, `${run.vp.width}-${run.theme}-L${run.level}-mine`)
    await ctx.close()
  }

  /* a weekend day without hours shows no line (CONTROL for "every working day") */
  const { p, ctx } = await open(browser, RUNS[0].vp, { ...RUNS[0], day: sat })
  await sleep(800)
  ok('line: a weekend day without hours shows no Working hours line', (await lineOf(p, sat)) === null && Boolean(await p.$(`${PAGE} [data-test=calphone-day][data-day="${sat}"]`)))
  await ctx.close()

  /* spec 107 v1.2 T015 (owner R11) at 390: the hours sheet's Team and
     Download tabs. A member without hours.read sees Mine only; a biz owner
     gets one card per member of a frozen period, approves, returns with a
     note, Approve all, downloads CSV and XLSX; nothing scrolls sideways.
     CONTROL: before T015 the Team tab is a placeholder, so every T015 check FAILs. */
  const frozen = hoursFrozenDay(mon, calAddDays)
  for (const [who, me] of [['member', HOURS_MEMBER], ['biz owner', HOURS_BIZ_OWNER]]) {
    const run = RUNS[1]
    const o = await open(browser, run.vp, { ...run, day: frozen, me })
    await o.p.click(`${ROOT} [data-test=calphone-menu]`)
    const item = await o.p.waitForSelector('[data-test=calphone-menu-hours]', { visible: true, timeout: 5000 }).catch(() => null)
    if (item) await item.click()
    await o.p.waitForSelector('[data-test=calphone-hours-sheet] [data-test=hours-panel-mine]', { visible: true, timeout: 10000 }).catch(() => null)
    if (who === 'member') {
      await sleep(800)
      ok('T015 390: a member without hours.read sees no Team tab', !(await o.p.$('[data-test=calphone-hours-sheet] [data-test=hours-panel-tab-team]')))
    } else {
      await o.p.waitForSelector('[data-test=calphone-hours-sheet] [data-test=hours-panel-tab-team]', { visible: true, timeout: 10000 }).catch(() => null)
      await driveHoursTeam(o.p, '[data-test=calphone-hours-sheet]', '390', ok, { layout: 'cards', shot: (n) => shot(o.p, `390-team-${n}`) })
      ok('T015 390: no sideways scroll with the Team and Download tabs', await sideways(o.p))
    }
    await o.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `calendar-phone: ${failed} FAILED` : `calendar-phone: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
