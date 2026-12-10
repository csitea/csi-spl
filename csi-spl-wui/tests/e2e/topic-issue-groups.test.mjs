// SPL-7662 (owner HUM-10, t1 topic 8c4ce6ab, msgs 2bae893f, 702d6801,
// b101d58e): topic header linked-issue controls — two accordion groups (OK for
// done/diss, NOK for all other statuses), placed in .topic-head__row2 right of
// the priority control, with a single not-done issue shown as a direct link
// chip between the OK and NOK icons.
//
// In real Chrome on the mock tenant, desktop (1440x900) and phone (390x844):
//   1 unlinked topic shows no issue controls and no accordion panel
//   2 topic with 1 not-done issue (seeded SPL-1 wip, 0 done): controls sit in
//     .topic-head__row2 right of prio; OK hidden (0); single chip SPL-1 links
//     to /issues?issue=SPL-1; NOK shows 1 and toggles accordion (key, title, status)
//   3 topic with done/diss + 1 not-done: OK shows 2, single chip sits BETWEEN
//     OK and NOK (1); clicking OK expands done list; clicking NOK switches
//     accordion (only one open at a time); keyboard Enter/Space/Escape works
//   4 topic with done + >=2 not-done: single chip disappears, OK/NOK both show
//     counts, clicking an accordion link opens /issues?issue=<KEY>
//   5 phone 390x844: tapping opens accordion with many issues; composer stays
//     inside the viewport and no horizontal overflow
//   6 no page errors
//
// Run:
//   node tests/e2e/topic-issue-groups.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/topic-issue-groups.test.mjs
//   SHOT_DIR=<dir> also saves desktop and phone screenshots
import { createRequire } from 'node:module'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WIDTHS = [1440, 390]
const LIVE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const UNLINKED = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const SHOT_DIR = process.env.SHOT_DIR || ''

const GROUPS = '[data-test=topic-issue-chips]'
const OK_BTN = '[data-test=topic-issue-group-done]'
const NOK_BTN = '[data-test=topic-issue-group-not-done]'
const SINGLE_CHIP = '[data-test=topic-issue-chip]'
const PANEL = '[data-test=topic-issue-panel]'
const PANEL_ITEM = '[data-test=topic-issue-panel-item]'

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
        headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function navTo(p, path) {
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, path)
}

/* Create issues linked to a topic through the real /issues UI (desktop or phone) */
async function seedViaIssuesPage(p, phone, items) {
  const onIssues = await p.evaluate(() => location.pathname.endsWith('/issues'))
  if (onIssues) {
    await navTo(p, '/lobby')
    await p.waitForFunction(() => !location.pathname.endsWith('/issues'), { timeout: 5000 })
  }
  await navTo(p, '/issues')
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  const keys = []
  for (const it of items) {
    await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: 8000 })
    await p.click('[data-test=issues-new]')
    const titleSel = phone ? '[data-test=issues-detail-title]' : '[data-test=issues-newrow-title]'
    const statusSel = phone ? '[data-test=issues-status]' : '[data-test=issues-newrow-status]'
    const discScope = phone ? '[data-test=issue-discussions]' : '[data-test=issues-newrow-discussions]'
    await p.waitForSelector(titleSel, { visible: true, timeout: 8000 })
    await p.type(titleSel, it.title)
    if (it.status && it.status !== 'eval') {
      await p.click(statusSel)
      await p.waitForSelector(`[data-test=issues-menu-option][data-value="${it.status}"]`, { visible: true, timeout: 5000 })
      await p.click(`[data-test=issues-menu-option][data-value="${it.status}"]`)
      await sleep(100)
    }
    if (it.taskId) {
      await p.waitForSelector(`${discScope} [data-test=issue-discussion-input]`, { visible: true, timeout: 8000 })
      await p.type(`${discScope} [data-test=issue-discussion-input]`, it.taskId)
      await p.click(`${discScope} [data-test=issue-discussion-add-btn]`)
      await p.waitForFunction((scope, tid) => Boolean(document.querySelector(`${scope} [data-test=issue-discussion][data-task="${tid}"]`)), { timeout: 8000 }, discScope, it.taskId)
    }
    await p.click('[data-test=issues-create]')
    if (phone) {
      /* On phone create opens the created issue detail; read its key from URL, then tap Back to list */
      const key = await p.waitForFunction(() => new URLSearchParams(location.search).get('issue') || false, { timeout: 8000 }).then((h) => h.jsonValue())
      keys.push(key)
      await p.click('[data-test=issues-detail-back]')
      await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: 8000 })
    } else {
      const key = await p.waitForFunction((title) => {
        if (document.querySelector('[data-test=issues-newrow]')) return false
        const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === title)
        return r ? r.getAttribute('data-key') : false
      }, { timeout: 8000 }, it.title).then((h) => h.jsonValue())
      keys.push(key)
    }
  }
  return keys
}

const readPanel = (p) => p.evaluate((sel, itemSel) => {
  const panel = document.querySelector(sel)
  if (!panel) return null
  return {
    group: panel.getAttribute('data-group') || '',
    items: [...panel.querySelectorAll(itemSel)].map((el) => ({
      key: el.getAttribute('data-key') || '',
      href: el.getAttribute('href') || '',
      text: el.textContent.replace(/\s+/g, ' ').trim(),
    })),
  }
}, PANEL, PANEL_ITEM)

if (SHOT_DIR) mkdirSync(SHOT_DIR, { recursive: true })
const server = await startServer()
const browser = await launch()
try {
  for (const W of WIDTHS) {
    console.log(`-- ${W} px`)
    const phone = W <= 820
    const p = await browser.newPage()
    const vp = phone ? { width: W, height: 844 } : { width: W, height: 900 }
    await setPageViewport(p, vp)
    const errors = []
    p.on('pageerror', (e) => errors.push(String(e && e.message)))
    await p.evaluateOnNewDocument(() => {
      try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private */ }
    })

    /* 1. Unlinked topic shows nothing */
    await p.goto(`${server.base}/t/${UNLINKED}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(p, vp)
    await p.waitForSelector('[data-test=topic-section]', { timeout: NAV_TIMEOUT })
    await sleep(1200)
    const empty = await p.evaluate((g, pan) => ({
      groups: document.querySelectorAll(g).length,
      panel: document.querySelectorAll(pan).length,
    }), GROUPS, PANEL)
    ok(`1 ${W}: unlinked topic shows no issue controls and no panel`, empty.groups === 0 && empty.panel === 0, empty)

    /* 2. Seeded LIVE topic: 0 done, 1 not-done (SPL-1 wip) */
    await navTo(p, `/channel/lobby?topic=${LIVE}`)
    await p.waitForSelector(GROUPS, { visible: true, timeout: 15000 })
    await p.waitForSelector('[data-testid=topic-priority]', { visible: true, timeout: 15000 })
    await sleep(200)
    const state1 = await p.evaluate((gSel, okSel, nokSel, chipSel) => {
      const g = document.querySelector(gSel)
      const row2 = document.querySelector('[data-test=topic-head-row2]')
      const prio = document.querySelector('[data-testid=topic-priority]')
      const okBtn = document.querySelector(okSel)
      const nokBtn = document.querySelector(nokSel)
      const chip = document.querySelector(chipSel)
      const gr = g?.getBoundingClientRect()
      const pr = prio?.getBoundingClientRect()
      return {
        inRow2: Boolean(g && row2 && row2.contains(g)),
        gapX: gr && pr ? Math.round(gr.left - pr.right) : null,
        sameRow: Boolean(gr && pr && Math.abs(gr.top - pr.top) < 16),
        rightOfPrio: Boolean(gr && pr && (gr.left >= pr.right + 10 || gr.top >= pr.bottom - 1)),
        hasOk: Boolean(okBtn),
        nokCount: nokBtn?.textContent?.trim() || '',
        nokExpanded: nokBtn?.getAttribute('aria-expanded') || '',
        chipKey: chip?.getAttribute('data-key') || '',
        chipHref: chip?.getAttribute('href') || '',
        chipText: chip?.textContent?.replace(/\s+/g, ' ').trim() || '',
      }
    }, GROUPS, OK_BTN, NOK_BTN, SINGLE_CHIP)
    const geomOk = !phone ? (state1.sameRow && state1.gapX !== null && state1.gapX >= 12 && state1.gapX <= 36) : state1.rightOfPrio
    ok(`2 ${W}: 1 not-done sits in row2 right of prio, OK hidden, single chip + NOK(1)`,
      state1.inRow2 && geomOk && !state1.hasOk && state1.nokCount === '1' && state1.nokExpanded === 'false' &&
      state1.chipKey === 'SPL-1' && /\/issues\?issue=SPL-1$/.test(state1.chipHref), state1)

    /* Click NOK toggles accordion open and closed */
    await p.click(NOK_BTN)
    await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
    const openNok1 = await readPanel(p)
    const expNok1 = await p.$eval(NOK_BTN, (el) => el.getAttribute('aria-expanded'))
    await p.click(NOK_BTN)
    const closedNok1 = await p.waitForSelector(PANEL, { hidden: true, timeout: 5000 }).then(() => true).catch(() => false)
    ok(`2b ${W}: clicking NOK expands accordion (key, title, status) and second click collapses it`,
      openNok1?.group === 'not_done' && openNok1.items.length === 1 && openNok1.items[0].key === 'SPL-1' &&
      /random/.test(openNok1.items[0].text) && /wip/.test(openNok1.items[0].text) &&
      expNok1 === 'true' && closedNok1, { openNok1, expNok1, closedNok1 })

    /* 3. Seed 2 closed issues (1 done, 1 diss) linked to LIVE => done=2, notDone=1 */
    await seedViaIssuesPage(p, phone, [
      { title: 'Done alpha task', status: 'done', taskId: LIVE },
      { title: 'Discarded beta task', status: 'diss', taskId: LIVE },
    ])
    await navTo(p, `/channel/lobby?topic=${LIVE}`)
    await p.waitForSelector(OK_BTN, { visible: true, timeout: 15000 })
    await sleep(200)
    const state2 = await p.evaluate((okSel, chipSel, nokSel) => {
      const okEl = document.querySelector(okSel)
      const chipEl = document.querySelector(chipSel)
      const nokEl = document.querySelector(nokSel)
      const rOk = okEl?.getBoundingClientRect()
      const rChip = chipEl?.getBoundingClientRect()
      const rNok = nokEl?.getBoundingClientRect()
      return {
        okCount: okEl?.textContent?.trim() || '',
        nokCount: nokEl?.textContent?.trim() || '',
        chipKey: chipEl?.getAttribute('data-key') || '',
        between: Boolean(rOk && rChip && rNok && rOk.right <= rChip.left + 2 && rChip.right <= rNok.left + 2),
      }
    }, OK_BTN, SINGLE_CHIP, NOK_BTN)
    ok(`3 ${W}: done(2) + single chip SPL-1 BETWEEN OK and NOK(1)`,
      state2.okCount === '2' && state2.nokCount === '1' && state2.chipKey === 'SPL-1' && state2.between, state2)

    /* Click OK -> opens done list; click NOK -> switches (only one open at a time) */
    await p.click(OK_BTN)
    await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
    const donePanel = await readPanel(p)
    const ariaAfterOk = await p.evaluate((a, b) => [document.querySelector(a)?.getAttribute('aria-expanded'), document.querySelector(b)?.getAttribute('aria-expanded')], OK_BTN, NOK_BTN)
    if (SHOT_DIR) {
      await p.screenshot({ path: join(SHOT_DIR, `topic-issue-groups-${W}-ok-open.png`) })
    }
    await p.click(NOK_BTN)
    await sleep(150)
    const nokPanel = await readPanel(p)
    const ariaAfterNok = await p.evaluate((a, b) => [document.querySelector(a)?.getAttribute('aria-expanded'), document.querySelector(b)?.getAttribute('aria-expanded')], OK_BTN, NOK_BTN)
    ok(`3b ${W}: OK shows 2 closed issues (done + diss), clicking NOK switches accordion (one open at a time)`,
      donePanel?.group === 'done' && donePanel.items.length === 2 &&
      donePanel.items.some((i) => /Done alpha task/.test(i.text) && /done/.test(i.text)) &&
      donePanel.items.some((i) => /Discarded beta task/.test(i.text) && /diss/.test(i.text)) &&
      ariaAfterOk[0] === 'true' && ariaAfterOk[1] === 'false' &&
      nokPanel?.group === 'not_done' && nokPanel.items.length === 1 &&
      ariaAfterNok[0] === 'false' && ariaAfterNok[1] === 'true',
      { donePanel, ariaAfterOk, nokPanel, ariaAfterNok })

    /* Keyboard: Escape closes; Enter/Space toggle; composer Escape (R7 N1) does not steal focus */
    await p.keyboard.press('Escape')
    const escClosed = await p.waitForSelector(PANEL, { hidden: true, timeout: 5000 }).then(() => true).catch(() => false)
    await p.focus(OK_BTN)
    await p.keyboard.press('Enter')
    const enterOpened = await p.waitForSelector(PANEL, { visible: true, timeout: 5000 }).then(() => true).catch(() => false)
    /* Escape inside panel closes and restores focus to toggle button */
    await p.focus(PANEL_ITEM)
    await p.keyboard.press('Escape')
    const panelEscClosed = await p.waitForSelector(PANEL, { hidden: true, timeout: 5000 }).then(() => true).catch(() => false)
    const refocusedOk = await p.evaluate((sel) => document.activeElement === document.querySelector(sel), OK_BTN)
    /* Re-open via Enter; real Escape in global composer (useComposerKeys.ts calls
       preventDefault without stopPropagation) leaves panel open & keeps focus;
       unhandled Escape outside nav/panel closes panel without stealing focus. */
    await p.keyboard.press('Enter')
    await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
    await p.focus('.composer textarea')
    await p.keyboard.press('Escape')
    await sleep(100)
    const compState = await p.evaluate((panSel) => {
      const ta = document.querySelector('.composer textarea')
      return {
        open: Boolean(document.querySelector(panSel)),
        focusKept: Boolean(ta && document.activeElement === ta),
      }
    }, PANEL)
    await p.focus('[data-testid=topic-priority-select]')
    await p.keyboard.press('Escape')
    const outsideEscClosed = await p.waitForSelector(PANEL, { hidden: true, timeout: 5000 }).then(() => true).catch(() => false)
    const outsideFocusKept = await p.evaluate(() => document.activeElement === document.querySelector('[data-testid=topic-priority-select]'))
    await p.focus(OK_BTN)
    await p.keyboard.press('Enter')
    await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
    await p.keyboard.press('Space')
    const spaceClosed = await p.waitForSelector(PANEL, { hidden: true, timeout: 5000 }).then(() => true).catch(() => false)
    ok(`3c ${W}: keyboard Escape closes, Enter/Space toggle, composer Escape never steals focus`,
      escClosed && enterOpened && panelEscClosed && refocusedOk &&
      compState.open && compState.focusKept && outsideEscClosed && outsideFocusKept && spaceClosed,
      { escClosed, enterOpened, panelEscClosed, refocusedOk, compState, outsideEscClosed, outsideFocusKept, spaceClosed })

    /* 4. Add a 2nd not-done issue => single chip disappears, NOK shows 2; link navigates */
    const seededOpen = await seedViaIssuesPage(p, phone, [
      { title: 'Open gamma task', status: 'todo', taskId: LIVE },
    ])
    await navTo(p, `/channel/lobby?topic=${LIVE}`)
    await p.waitForSelector(NOK_BTN, { visible: true, timeout: 15000 })
    await sleep(200)
    const state3 = await p.evaluate((okSel, chipSel, nokSel) => ({
      okCount: document.querySelector(okSel)?.textContent?.trim() || '',
      nokCount: document.querySelector(nokSel)?.textContent?.trim() || '',
      singleCount: document.querySelectorAll(chipSel).length,
    }), OK_BTN, SINGLE_CHIP, NOK_BTN)
    if (SHOT_DIR && !phone) {
      await p.screenshot({ path: join(SHOT_DIR, `topic-issue-groups-${W}-collapsed.png`) })
    }
    await p.click(NOK_BTN)
    await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
    const twoOpenPanel = await readPanel(p)
    const targetKey = seededOpen[0]
    await p.click(`${PANEL_ITEM}[data-key="${targetKey}"]`)
    const jumped = await p.waitForFunction((k) => location.pathname.endsWith('/issues') && new URLSearchParams(location.search).get('issue') === k,
      { timeout: 10000 }, targetKey).then(() => true).catch(() => false)
    ok(`4 ${W}: >=2 not-done hides single chip, NOK shows 2, clicking accordion item navigates to issue`,
      state3.okCount === '2' && state3.nokCount === '2' && state3.singleCount === 0 &&
      twoOpenPanel?.items.length === 2 && jumped, { state3, twoOpenPanel, targetKey, jumped })

    /* 5. Phone 390x844: expanding accordion does not push composer off screen and causes no x-overflow */
    if (phone) {
      await seedViaIssuesPage(p, phone, Array.from({ length: 8 }, (_, idx) => ({
        title: `Extra done issue ${idx + 1}`,
        status: 'done',
        taskId: LIVE,
      })))
      await navTo(p, `/channel/lobby?topic=${LIVE}`)
      await p.waitForSelector(OK_BTN, { visible: true, timeout: 15000 })
      await p.click(OK_BTN)
      await p.waitForSelector(PANEL, { visible: true, timeout: 5000 })
      await sleep(200)
      if (SHOT_DIR) {
        await p.screenshot({ path: join(SHOT_DIR, `topic-issue-groups-${W}-many-open.png`) })
      }
      const fit = await p.evaluate((panSel) => {
        const comp = document.querySelector('.composer')
        const cr = comp?.getBoundingClientRect()
        const panel = document.querySelector(panSel)
        const pr = panel?.getBoundingClientRect()
        return {
          noXScroll: document.documentElement.scrollWidth <= window.innerWidth + 1,
          composerVisible: Boolean(cr && cr.height > 0 && cr.top >= 0 && cr.bottom <= window.innerHeight + 1),
          panelHeight: pr ? Math.round(pr.height) : 0,
          panelScrollable: Boolean(panel && panel.scrollHeight >= panel.clientHeight),
          composerRect: cr ? { top: Math.round(cr.top), bottom: Math.round(cr.bottom), h: Math.round(cr.height) } : null,
        }
      }, PANEL)
      ok(`5 ${W}: accordion with 10 issues keeps composer on screen and no x-overflow`,
        fit.noXScroll && fit.composerVisible && fit.panelHeight > 0 && fit.panelHeight < 360, fit)
    }

    const mine = errors.filter((e) => !/Failed to fetch dynamically imported module/.test(e))
    ok(`6 ${W}: no page errors`, mine.length === 0, mine)
    await p.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
