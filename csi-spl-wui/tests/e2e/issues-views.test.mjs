// SPL-1028 (owner, prd t1 topic 89485c7a): "introduce the Linear-style
// grouping of issues in views, i.e. the default is a list, but there could be
// a view by status as well". In a real browser, mock tenant, 1440 px:
//   V0  control: the default is the list - no group headers
//   V1  By status: one group per status in the workflow order, each with its
//       count, every row under its own status
//   V2  a group folds and unfolds; the count stays
//   V3  a row dragged onto another group takes that status
//   V4  a group's + files the new row straight into that status
//   V5  the Status cell moves a row to its new group; the cells stay editable
//   V6  signed in, the view is the person's (the issues_view claim) and a
//       switch is sent to the hub as {"issues_view": ...}
//
//   pnpm run test:e2e issues-views
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-views
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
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
        defaultViewport: { width: 1440, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const ORDER = ['eval', 'todo', 'wip', 'diss', 'blocked', 'onhold', 'qas', 'done']
const row = (key) => `[data-test=issues-row][data-key="${key}"]`

/* what the sheet shows: each group's status, count and the rows under it */
const layout = (p) => p.evaluate(() => [...document.querySelectorAll('[data-test=issues-group]')].map((g) => ({
  status: g.getAttribute('data-status'),
  head: Boolean(g.querySelector('[data-test=issues-group-h]')),
  count: Number(g.querySelector('[data-test=issues-group-count]')?.textContent || -1),
  rows: [...g.querySelectorAll('[data-test=issues-row]')].map((r) => ({ key: r.getAttribute('data-key'), status: r.querySelector('[data-test=issues-row-status]').getAttribute('data-status') })),
})))

// a private per-run dir by default: a fixed name in the shared /tmp is owned by
// whichever OS user ran first, and the next user's screenshot fails EACCES.
const shot = process.env.ISSUES_SHOTS || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.goto(server.base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-table]', { visible: true, timeout: NAV_TIMEOUT })

  async function createRow(title, status) {
    await p.click('[data-test=issues-new]')
    await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
    await p.type('[data-test=issues-new-attr_context]', 'why')
    await p.type('[data-test=issues-newrow-title]', title)
    await p.keyboard.press('Enter')
    const key = await p.waitForFunction((want) => {
      const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === want)
      return r ? r.getAttribute('data-key') : false
    }, { timeout: 5000 }, title).then((h) => h.jsonValue())
    if (status && status !== 'todo') {
      await p.click(`${row(key)} [data-test=issues-row-status]`)
      await p.waitForSelector(`[data-test=issues-menu-option][data-value="${status}"]`, { visible: true, timeout: 5000 })
      await p.click(`[data-test=issues-menu-option][data-value="${status}"]`)
      await p.waitForFunction((sel, st) => document.querySelector(sel)?.getAttribute('data-status') === st, { timeout: 5000 }, `${row(key)} [data-test=issues-row-status]`, status)
    }
    return key
  }
  const a = await createRow('Todo one', 'todo')
  const b = await createRow('Todo two', 'todo')
  const c = await createRow('In progress', 'wip')
  const d = await createRow('Being checked', 'qas')

  /* V0: the control */
  const v0 = await layout(p)
  const radios0 = await p.$$eval('[data-test=issues-view]', (els) => els.map((e) => [e.getAttribute('data-value'), e.getAttribute('aria-checked')]))
  ok('V0 the default view is the list: one group, no headers; the switch reads List',
    v0.length === 1 && !v0[0].head && v0[0].rows.length === 4 && JSON.stringify(radios0) === JSON.stringify([['list', 'true'], ['status', 'false']]), { v0: v0.map((g) => [g.status, g.head, g.rows.length]), radios0 })

  /* V1: by status */
  await p.click('[data-test=issues-view][data-value="status"]')
  await p.waitForSelector('[data-test=issues-group-h]', { visible: true, timeout: 5000 })
  const v1 = await layout(p)
  const placed = v1.every((g) => g.rows.every((r) => r.status === g.status) && g.count === g.rows.length)
  const counts = Object.fromEntries(v1.map((g) => [g.status, g.count]))
  /* the header is a full-width table row (a stale rule once made it a narrow flex box) */
  const hw = await p.evaluate(() => {
    const tr = document.querySelector('[data-test=issues-group-h]')
    return { tr: getComputedStyle(tr).display, w: Math.round(tr.querySelector('th').getBoundingClientRect().width), table: Math.round(document.querySelector('[data-test=issues-table]').getBoundingClientRect().width) }
  })
  ok('V1a each group header is a table row as wide as the sheet', hw.tr === 'table-row' && hw.w >= hw.table - 2, hw)
  ok('V1 By status: one group per status in the workflow order, each with its count, every row under its status',
    JSON.stringify(v1.map((g) => g.status)) === JSON.stringify(ORDER) && v1.every((g) => g.head) && placed &&
      counts.todo === 2 && counts.wip === 1 && counts.qas === 1 && counts.eval === 0, { order: v1.map((g) => g.status), counts, placed })
  await p.screenshot({ path: `${shot}/views-status.png` }).catch(() => {})

  /* V2: fold and unfold */
  await p.click('[data-test=issues-group][data-status="todo"] [data-test=issues-group-fold]')
  await sleep(200)
  const fold = await p.$eval('[data-test=issues-group][data-status="todo"]', (g) => ({ rows: g.querySelectorAll('[data-test=issues-row]').length, count: g.querySelector('[data-test=issues-group-count]').textContent.trim(), exp: g.querySelector('[data-test=issues-group-fold]').getAttribute('aria-expanded') }))
  await p.click('[data-test=issues-group][data-status="todo"] [data-test=issues-group-fold]')
  await sleep(200)
  const unfold = await p.$eval('[data-test=issues-group][data-status="todo"]', (g) => g.querySelectorAll('[data-test=issues-row]').length)
  ok('V2 a group folds (rows hidden, count kept, aria-expanded false) and unfolds', fold.rows === 0 && fold.count === '2' && fold.exp === 'false' && unfold === 2, { fold, unfold })

  /* V3: drag a row onto another group (the page's own drag handlers, a real DataTransfer) */
  await p.evaluate((from, toStatus) => {
    const src = document.querySelector(from)
    const dst = document.querySelector(`[data-test=issues-group][data-status="${toStatus}"]`)
    const dt = new DataTransfer()
    src.dispatchEvent(new DragEvent('dragstart', { bubbles: true, cancelable: true, dataTransfer: dt }))
    dst.dispatchEvent(new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt }))
    dst.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt }))
    src.dispatchEvent(new DragEvent('dragend', { bubbles: true, cancelable: true, dataTransfer: dt }))
  }, row(a), 'blocked')
  await p.waitForFunction((k) => document.querySelector(`[data-test=issues-group][data-status="blocked"] [data-test=issues-row][data-key="${k}"]`), { timeout: 5000 }, a).catch(() => {})
  const v3 = await layout(p)
  const byStatus = Object.fromEntries(v3.map((g) => [g.status, g.rows.map((r) => r.key)]))
  const drag = await p.$eval(row(a), (el) => el.getAttribute('draggable'))
  ok('V3 a row dragged onto 05-blocked takes that status and moves there (the drag is the status change)',
    drag === 'true' && byStatus.blocked.includes(a) && !byStatus.todo.includes(a) && byStatus.todo.includes(b), { drag, blocked: byStatus.blocked, todo: byStatus.todo })

  /* V4: a group's + */
  await p.click('[data-test=issues-group][data-status="onhold"] [data-test=issues-group-add]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  const draftStatus = await p.$eval('[data-test=issues-newrow-status]', (el) => el.getAttribute('data-status'))
  await p.type('[data-test=issues-newrow-title]', 'Waiting on purpose')
  await p.keyboard.press('Enter')
  const e = await p.waitForFunction(() => {
    const r = [...document.querySelectorAll('[data-test=issues-group][data-status="onhold"] [data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === 'Waiting on purpose')
    return r ? r.getAttribute('data-key') : false
  }, { timeout: 5000 }).then((h) => h.jsonValue(), () => '')
  ok('V4 a group\'s + opens the new row already in that status; Enter stores it in that group', draftStatus === 'onhold' && Boolean(e), { draftStatus, e })

  /* V5: the Status cell moves the row; a title still edits in place */
  await p.click(`${row(c)} [data-test=issues-row-status]`)
  await p.waitForSelector('[data-test=issues-menu-option][data-value="done"]', { visible: true, timeout: 5000 })
  await p.click('[data-test=issues-menu-option][data-value="done"]')
  await p.waitForFunction((k) => document.querySelector(`[data-test=issues-group][data-status="done"] [data-test=issues-row][data-key="${k}"]`), { timeout: 5000 }, c).catch(() => {})
  await p.click(`${row(d)} [data-test=issues-row-title-edit]`)
  await p.waitForSelector('[data-test=issues-row-title-input]', { visible: true, timeout: 5000 })
  await p.keyboard.press('End')
  await p.type('[data-test=issues-row-title-input]', ' again')
  await p.keyboard.press('Enter')
  await sleep(300)
  const v5 = await layout(p)
  const v5s = Object.fromEntries(v5.map((g) => [g.status, g.rows.map((r) => r.key)]))
  const dTitle = await p.$eval(`${row(d)} .issues-title`, (el) => el.textContent.trim())
  ok('V5 the Status cell moves a row to its new group; the title still edits in place in the grouped view',
    v5s.done.includes(c) && !v5s.wip.includes(c) && dTitle === 'Being checked again', { done: v5s.done, wip: v5s.wip, dTitle })

  /* back to the list: the same rows, flat */
  await p.click('[data-test=issues-view][data-value="list"]')
  await sleep(300)
  const back = await layout(p)
  ok('V0b List again: one flat group with every row', back.length === 1 && !back[0].head && back[0].rows.length === 5, back.map((g) => [g.status, g.rows.length]))

  /* V6: signed in, the view is the person's claim; a switch goes to the hub */
  const puts = []
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    if (req.method() === 'PUT' && req.url().includes('/preferences')) {
      puts.push(req.postData())
      const body = JSON.parse(req.postData() || '{}')
      return req.respond({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': new URL(server.base).origin, 'access-control-allow-credentials': 'true' }, body: JSON.stringify(body) })
    }
    return req.continue()
  })
  /* SPL-4648: ?view= beats the claim, and the clicks above wrote it: this is a tab with no ?view= */
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.replace({ query: {} }))
  await sleep(300)
  await p.evaluate(() => {
    const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    s.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', issues_view: 'status' })
  })
  await sleep(400)
  const claimView = await p.$$eval('[data-test=issues-group-h]', (els) => els.length)
  await p.click('[data-test=issues-view][data-value="list"]')
  await sleep(600)
  const after = await p.evaluate(() => ({
    heads: document.querySelectorAll('[data-test=issues-group-h]').length,
    claim: document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').claims?.issues_view,
  }))
  ok('V6 signed in, the issues_view claim picks the view (status); List is sent as {"issues_view":"list"} and the claim follows',
    claimView === 8 && after.heads === 0 && after.claim === 'list' && puts.some((x) => JSON.parse(x).issues_view === 'list'), { claimView, after, puts })

  /* SPL-7077 (owner HUM-10, t1 327bbab9): per-epic Status filter adds 10-archived and non-archived; All includes archived */
  {
    const actx = await browser.createBrowserContext()
    const ap = await actx.newPage()
    ap.on('pageerror', (err) => errors.push(String(err && err.message)))
    await ap.setViewport({ width: 1440, height: 900 })
    await ap.goto(server.base + '/issues?epic=SPL-1&view=list', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await ap.waitForSelector('[data-test=issues-table]', { visible: true, timeout: NAV_TIMEOUT })
    const waitKeys = (page, want, sel = '[data-test=issues-row]') =>
      page.waitForFunction((s, w) => [...document.querySelectorAll(s)].map((el) => el.getAttribute('data-key')).sort().join() === w, { timeout: 8000 }, sel, want.slice().sort().join()).then(() => true, () => false)
    const addEpicRow = async (title) => {
      await ap.click('[data-test=issues-new]')
      await ap.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
      await ap.type('[data-test=issues-new-attr_context]', 'why')
      await ap.type('[data-test=issues-newrow-title]', title)
      await ap.keyboard.press('Enter')
      return ap.waitForFunction((want) => {
        const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === want)
        return r ? r.getAttribute('data-key') : false
      }, { timeout: 8000 }, title).then((h) => h.jsonValue())
    }
    /* the router replace lands after the list re-renders: wait for the address, not one read of it */
    const waitStatusQ = (want) => ap.waitForFunction((w) => new URL(window.location.href).searchParams.get('status') === w, { timeout: 8000 }, want)
      .then(() => want, () => ap.evaluate(() => new URL(window.location.href).searchParams.get('status')))
    const pickSt = async (sel) => {
      await ap.click('[data-test=issues-filter-status-btn]')
      await ap.waitForSelector(sel, { visible: true, timeout: 5000 })
      await ap.click(sel)
    }
    await ap.click('[data-test=issues-filter-status-btn]')
    await ap.waitForSelector('[data-test=issues-filter-status-all]', { visible: true, timeout: 5000 })
    const ddOpts = await ap.evaluate(() => ({
      all: Boolean(document.querySelector('[data-test=issues-filter-status-all]')),
      nonArch: Boolean(document.querySelector('[data-test=issues-filter-status-non-archived]')),
      last: [...document.querySelectorAll('[data-test=issues-filter-status-opt]')].map((el) => [el.getAttribute('data-value'), el.querySelector('.issues-status-code')?.textContent.trim()]).pop(),
    }))
    await ap.click('[data-test=issues-filter-status-all]')
    ok('A1 per-epic Status filter includes All, Non-archived and 10-archived', ddOpts.all && ddOpts.nonArch && ddOpts.last?.[0] === 'archived' && ddOpts.last?.[1] === '10-archived', ddOpts)

    const liveKey = await addEpicRow('Active epic work')
    const archKey = await addEpicRow('Archived epic work')
    await ap.click(row(archKey), { button: 'right' })
    await ap.waitForSelector('[data-test=issues-ctxmenu-archive]', { visible: true, timeout: 5000 })
    await ap.click('[data-test=issues-ctxmenu-archive]')
    await ap.waitForSelector('[data-testid=issues-cascade-confirm]', { visible: true, timeout: 5000 })
    await ap.click('[data-testid=issues-cascade-confirm]')
    await ap.waitForFunction(() => !document.querySelector('[data-testid=issues-cascade-confirm]'), { timeout: 8000 })
    const bothShown = await waitKeys(ap, [liveKey, archKey])
    const archStyle = await ap.waitForFunction((sel) => {
      const r = document.querySelector(sel)
      if (!r || r.getAttribute('data-archived') !== 'true') return false
      return {
        opacity: parseFloat(getComputedStyle(r).opacity),
        pill: r.querySelector('[data-test=issues-row-archived]')?.textContent.trim() || '',
        stAttr: r.querySelector('[data-test=issues-row-status]')?.getAttribute('data-status'),
        stText: r.querySelector('[data-test=issues-row-status]')?.textContent.trim(),
      }
    }, { timeout: 8000 }, row(archKey)).then((h) => h.jsonValue(), () => null)
    ok('A2 per-epic All shows live + archived; archived row is muted with pill and 10-archived status',
      bothShown && Boolean(archStyle) && archStyle.opacity < 0.9 && Boolean(archStyle.pill) && archStyle.stAttr === 'archived' && archStyle.stText === '10-archived', { bothShown, archStyle })

    await pickSt('[data-test=issues-filter-status-opt][data-value="archived"]')
    const onlyArch = await waitKeys(ap, [archKey])
    const qArch = await waitStatusQ('archived')
    ok('A3 10-archived filter shows only archived issue and sets status=archived', onlyArch && qArch === 'archived', { onlyArch, qArch })

    await pickSt('[data-test=issues-filter-status-non-archived]')
    const onlyLive = await waitKeys(ap, [liveKey])
    const qNon = await waitStatusQ('non-archived')
    ok('A4 Non-archived filter shows only live issue and sets status=non-archived', onlyLive && qNon === 'non-archived', { onlyLive, qNon })

    await pickSt('[data-test=issues-filter-status-all]')
    const backAll = await waitKeys(ap, [liveKey, archKey])
    await ap.click('[data-test=issues-view][data-value="status"]')
    await ap.waitForSelector('[data-test=issues-group][data-status="archived"]', { visible: true, timeout: 8000 })
    const grpInfo = await ap.$eval('[data-test=issues-group][data-status="archived"]', (g) => ({
      count: g.querySelector('[data-test=issues-group-count]')?.textContent.trim(),
      hasAdd: Boolean(g.querySelector('[data-test=issues-group-add]')),
      rows: [...g.querySelectorAll('[data-test=issues-row]')].map((r) => r.getAttribute('data-key')),
    }))
    ok('A5 By status per epic has 10-archived group holding archived row with no + button',
      backAll && grpInfo.count === '1' && !grpInfo.hasAdd && grpInfo.rows.join() === archKey, { backAll, grpInfo })

    await ap.click(`${row(archKey)} .issues-title`)
    await ap.waitForSelector('[data-test=issues-detail-archived]', { visible: true, timeout: 8000 })
    const detailText = await ap.$eval('[data-test=issues-detail-archived]', (el) => el.textContent.trim())
    ok('A6 clicking an archived row opens its modal with 10-archived badge', detailText.includes('10-archived'), { detailText })
    await ap.keyboard.press('Escape')
    await ap.waitForFunction(() => !document.querySelector('[data-test=issues-detail]'), { timeout: 5000 })

    await ap.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push({ path: '/issues', query: { view: 'list' } }))
    const globalOnlyLive = await waitKeys(ap, [liveKey])
    await ap.click('[data-test=issues-filter-status-btn]')
    await ap.waitForSelector('[data-test=issues-filter-status-all]', { visible: true, timeout: 5000 })
    const globalDd = await ap.evaluate(() => ({
      nonArch: Boolean(document.querySelector('[data-test=issues-filter-status-non-archived]')),
      arch: Boolean(document.querySelector('[data-test=issues-filter-status-opt][data-value="archived"]')),
    }))
    await ap.click('[data-test=issues-filter-status-all]')
    ok('A7 global /issues keeps omitting archived rows and hides 10-archived / non-archived options', globalOnlyLive && !globalDd.nonArch && !globalDd.arch, { globalOnlyLive, globalDd })
    await actx.close()

    const mctx = await browser.createBrowserContext()
    const mp = await mctx.newPage()
    mp.on('pageerror', (err) => errors.push(String(err && err.message)))
    const phoneVp = { width: 390, height: 844, isMobile: true, hasTouch: true }
    await setPageViewport(mp, phoneVp)
    await mp.goto(server.base + '/issues?epic=SPL-1&view=list', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(mp, phoneVp)
    const addMobile = async (title) => {
      await mp.click('[data-test=issues-new]')
      await mp.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
      await mp.type('[data-test=issues-new-attr_context]', 'why')
      await mp.type('[data-test=issues-detail-title]', title)
      await mp.click('[data-test=issues-create]')
      await mp.waitForSelector('[data-test=issues-detail-back]', { visible: true, timeout: 5000 })
      const key = await mp.$eval('[data-test=issues-detail-key]', (el) => el.textContent.trim())
      await mp.click('[data-test=issues-detail-back]')
      await mp.waitForSelector(`[data-test=issues-card][data-key="${key}"]`, { visible: true, timeout: 8000 })
      return key
    }
    const mLive = await addMobile('Phone active')
    const mArch = await addMobile('Phone archived')
    await mp.click(`[data-test=issues-card][data-key="${mArch}"]`)
    await mp.waitForSelector('[data-test=issues-detail-archive]', { visible: true, timeout: 5000 })
    await mp.click('[data-test=issues-detail-archive]')
    await mp.waitForSelector('[data-test=issues-detail-back]', { visible: true, timeout: 5000 })
    await mp.click('[data-test=issues-detail-back]')
    const phoneBoth = await waitKeys(mp, [mLive, mArch], '[data-test=issues-card]')
    const cardPill = await mp.waitForFunction((k) => document.querySelector(`[data-test=issues-card][data-key="${k}"] [data-test=issues-card-archived]`)?.textContent.trim() || false, { timeout: 8000 }, mArch).then((h) => h.jsonValue(), () => '')
    await mp.click('[data-test=issues-filters-open]')
    await mp.waitForSelector('[data-test=issues-filter-status-m]', { visible: true, timeout: 5000 })
    const phoneOpts = await mp.evaluate(() => ({
      nonArch: Boolean(document.querySelector('[data-test=issues-filter-status-m-opt][data-value="non-archived"]')),
      arch: Boolean(document.querySelector('[data-test=issues-filter-status-m-opt][data-value="archived"]')),
    }))
    await mp.click('[data-test=issues-filter-status-m-opt][data-value="archived"]')
    await mp.click('[data-test=issues-filter-sheet-done]')
    const phoneOnlyArch = await waitKeys(mp, [mArch], '[data-test=issues-card]')
    ok('A8 phone per-epic view shows archived card with pill and filters by 10-archived', phoneBoth && Boolean(cardPill) && phoneOpts.nonArch && phoneOpts.arch && phoneOnlyArch, { phoneBoth, cardPill, phoneOpts, phoneOnlyArch })
    await mctx.close()
  }

  const wide = await p.evaluate(() => ({ sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth }))
  ok('X1 no horizontal page scroll', wide.sw <= wide.cw + 1, wide)
  const mine = errors.filter((x) => !/Failed to fetch dynamically imported module|ResizeObserver loop/.test(x))
  ok('X2 no page errors', mine.length === 0, mine)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  console.log(failed.map((r) => r.name).join('\n'))
  process.exit(1)
}
