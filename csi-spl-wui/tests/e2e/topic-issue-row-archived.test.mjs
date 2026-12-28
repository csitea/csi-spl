// SPL-9716 (owner HUM-10, t1 96cccb6b msg ef2cbff5): "The list of hte issues
// disappears from time to time. A long discussion with having done issues ,
// must not have an empty issues list in the issues slider - they all should be
// there ."
//
// In a real browser on the mock tenant, desktop (1440 px) and phone (360 px),
// the discussion TOPIC that three archived issues link (done, diss, todo):
//   1 the row shows, folded: "0 in progress of 3 issues"
//   2 unfolded, all three chips, each with the word "Archived", in the
//     aria-label too; the row does not make the page scroll sideways
//   3 a click on an archived chip opens that issue
//   4 with 40 open issues beside them (more than the Issues tab's page of 30):
//     "0 in progress of 43 issues", 43 chips, the archived three last
//   5 a first read that fails, a second that works: the row shows, the
//     discussion not opened again
//   6 (desktop) every try fails: 5 reads, then none; "online" brings the row
//   7 a discussion no issue links still shows no row
//   8 no page errors
// SPL-9725 (owner HUM-10, msg 821eda01): "even if there are 8 issues which are
// archived and 1 which is work in progress ... what I want to see is how many
// are work in progress out of the total, and then drill down into how many have
// been done. Or have been archived":
//   9 his example, one wip and 8 archived (one of them still wip): "1 in
//     progress of 9 issues", one line high; opened, the groups In progress 1
//     and Done 8, no group without an issue
//  10 every status beside archived ones: the three groups in their order, each
//     issue in its own, the counts add up to the line's
//  11 one issue: "1 in progress of 1 issue"
//  12 (phone) in the longest language and in Hebrew the line is one line, not
//     cut, and inside the screen
// SPL-9810 (owner HUM-10, t1 88cf7e74 msg a0c67034): "now when one opens a
// discussion the issues progress section opens as well, but it should be closed
// when one opens the topic by default":
//  13 discussion A opened, its row opened; B: closed; back to A (a link, Back,
//     Forward, two opened fast one after the other, the pane closed and opened
//     again): closed, and no frame of the newly opened one drew it open
//  14 while A is on screen the row stays as the reader set it: a message sent
//     into it, the connection back, the browser tab hidden and shown again
//  15 Enter and Space on the button open and close it, aria-expanded says which
//  16 a reload: closed; the value older versions stored as "open": closed, on
//     the channel's address and on /t/<id>, and no frame drew it open
//  17 a click stores nothing
//  18 the pane closed and the same discussion clicked again before the address
//     has dropped ?topic=: it opens and stays open
// CONTROL of 18: the late drop closed the pane the click had just opened.
// CONTROL of 13, 16, 17: before SPL-9810 the choice was stored per person for
// every discussion, so once opened the row was open in each one.
// CONTROL: before SPL-9716 the read left archived issues out, so 1-3 find no
// row and 4 counts 40; a failed read was final, so 5 and 6 find no row.
//
// A read fails here by the mock hub's own parse of the query: the page's
// URLSearchParams throws a 503 for "discussion=<TOPIC>" while __failReads > 0,
// so the same case runs on a bundle from before the fix.
// CONTROL of 9-12: before SPL-9725 the line read "9 issues (1 open)" and the
// opened list had no groups.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/topic-issue-row-archived.test.mjs   # what CI does
//   SHOTS=<dir> also writes the row folded and unfolded, per width
import { readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WIDTHS = [1440, 360]
const TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const UNLINKED = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const ROW = '[data-test=topic-issue-chips]'
const FOLD = '[data-test=topic-issue-chips-toggle]'
const CHIP = '[data-test=topic-issue-chip]'
const PANE = '[data-test=topic-section] [data-test=topic-heading]'
const GROUP = '[data-test=topic-issue-group]'
const DUE = [{ title: 'ended well', status: 'done' }, { title: 'dropped', status: 'diss' }, { title: 'put away undone', status: 'todo' }]
const many = (n, status) => Array.from({ length: n }, (_, k) => ({ title: `${status} ${k}`, status }))
/* his example: the first is in progress, the 8 after it are archived */
const HIS = [...many(1, 'wip'), ...many(6, 'done'), ...many(1, 'wip'), ...many(1, 'todo')]
/* every status, then two archived */
const EVERY = ['done', 'todo', 'wip', 'diss', 'blocked', 'onhold', 'qas', 'eval', 'wip', 'todo'].map((status, k) => ({ title: `every ${k}`, status }))

const results = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

/* a page of its own storage: `seed` more open issues, then the `due` ones, archived from the `live`-th on; the first `fail` reads refused */
async function newPage(browser, W, { seed = 0, fail = 0, due = DUE, live = 0 } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await setPageViewport(p, { width: W, height: W > 820 ? 900 : 780 })
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((due, live, seed, fail, topic) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.issues-seed', String(seed))
      localStorage.setItem('spool.mock.issues-due', JSON.stringify(due))
      localStorage.setItem('spool.mock.issues-archived', JSON.stringify(due.map((_, k) => `SPL-${seed + 2 + k}`).slice(live)))
    } catch { /* private mode */ }
    window.__failReads = fail
    window.__reads = 0
    const Real = window.URLSearchParams
    window.URLSearchParams = class extends Real {
      constructor(init) {
        if (typeof init === 'string' && init.includes(`discussion=${topic}`)) {
          window.__reads++
          if (window.__failReads > 0) {
            window.__failReads--
            throw Object.assign(new Error('spool 503 unavailable'), { status: 503, token: 'unavailable' })
          }
        }
        super(init)
      }
    }
  }, due, live, seed, fail, TOPIC)
  return { p, errors, close: () => ctx.close() }
}

const openTopic = async (p, base, id, locale = '') => {
  await p.goto(`${base}${locale}/t/${id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(PANE, { visible: true, timeout: NAV_TIMEOUT })
}
const rowText = (p, timeout = 10000) => p.waitForSelector(FOLD, { visible: true, timeout })
  .then((h) => h.evaluate((b) => b.textContent.replace(/\s+/g, ' ').trim())).catch(() => '')
const chipsOf = async (p) => {
  await p.click(FOLD).catch(() => {})
  await p.waitForSelector(CHIP, { visible: true, timeout: 5000 }).catch(() => {})
  return p.$$eval(CHIP, (cs) => cs.map((c) => ({ key: c.dataset.key, text: c.textContent.replace(/\s+/g, ' ').trim(), aria: c.getAttribute('aria-label') })))
}
/* the opened row's groups: id, heading, the chips' keys */
const groupsOf = (p) => p.$$eval(GROUP, (gs, chip) => gs.map((g) => ({
  id: g.dataset.group,
  head: g.querySelector('[data-test=topic-issue-group-head]').textContent.replace(/\s+/g, ' ').trim(),
  seen: g.querySelector('[data-test=topic-issue-group-head]').getClientRects().length > 0,
  keys: [...g.querySelectorAll(chip)].map((c) => c.dataset.key),
})), CHIP)
/* the folded line: lines of text, cut or not, inside the screen or not */
const lineBox = (p) => p.$eval(FOLD, (b) => {
  const span = b.querySelector('span:last-child')
  const range = document.createRange()
  range.selectNodeContents(span)
  const r = b.getBoundingClientRect()
  return { lines: new Set([...range.getClientRects()].map((c) => Math.round(c.top))).size, cut: span.scrollWidth > span.clientWidth, inside: r.left >= 0 && r.right <= innerWidth }
}).catch(() => null)
const fits = (b) => b?.lines === 1 && !b.cut && b.inside
async function shot(p, name) {
  if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/${name}.png` })
}

async function archivedRow(browser, base, W) {
  const { p, errors, close } = await newPage(browser, W)
  await openTopic(p, base, TOPIC)
  const line = await rowText(p)
  ok(`1 ${W}: a discussion whose issues are all archived shows its row, none in progress`, line === '0 in progress of 3 issues', line)
  await shot(p, `row-folded-${W}`)
  const chips = await chipsOf(p)
  const wide = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  await shot(p, `row-unfolded-${W}`)
  ok(`2 ${W}: unfolded, all three chips say Archived, in the aria-label too, and nothing scrolls sideways`,
    chips.length === 3 && chips.every((c) => / Archived$/.test(c.text) && /^Linked issue SPL-\d+: (done|diss|todo), Archived$/.test(c.aria)) && wide <= 0, { chips, wide })
  await p.click(`${CHIP}[data-key="SPL-2"]`).catch(() => {})
  const opened = await p.waitForFunction((title) => new URLSearchParams(location.search).get('issue') === 'SPL-2' &&
    document.querySelector('[data-test=issue-discussions]') &&
    (document.body.innerText.includes(title) || [...document.querySelectorAll('input, textarea')].some((i) => i.value === title)),
  { timeout: 10000 }, DUE[0].title).then(() => true).catch(() => false)
  ok(`3 ${W}: a click on an archived chip opens that issue`, opened, await p.evaluate(() => location.pathname + location.search))
  await openTopic(p, base, UNLINKED)
  /* the row's read ends after the pane is drawn: give it its time before counting none */
  await new Promise((r) => setTimeout(r, 1500))
  ok(`7 ${W}: a discussion no issue links shows no row`, await p.$(ROW) === null)
  ok(`8 ${W}: no page errors`, errors.length === 0, errors)
  await close()
}

async function manyIssues(browser, base, W) {
  const { p, close } = await newPage(browser, W, { seed: 40 })
  await openTopic(p, base, TOPIC)
  const line = await rowText(p)
  const chips = await chipsOf(p)
  const last = chips.slice(-3).map((c) => c.key).sort()
  ok(`4 ${W}: 40 open and 3 archived issues: all 43 counted and drawn, the archived ones last`,
    line === '0 in progress of 43 issues' && chips.length === 43 && last.join() === 'SPL-42,SPL-43,SPL-44' && chips.slice(0, 40).every((c) => !/Archived/.test(c.text)),
    { line, n: chips.length, last })
  await close()
}

async function failedReads(browser, base, W) {
  const one = await newPage(browser, W, { fail: 1 })
  await openTopic(one.p, base, TOPIC)
  const line = await rowText(one.p)
  ok(`5 ${W}: the first read fails, the row still comes, the discussion not opened again`, line === '0 in progress of 3 issues',
    { line, reads: await one.p.evaluate(() => window.__reads) })
  await one.close()
  if (W < 821) return
  const all = await newPage(browser, W, { fail: 1000 })
  await openTopic(all.p, base, TOPIC)
  await all.p.waitForFunction(() => window.__reads >= 5, { timeout: 25000 }).catch(() => {})
  /* the pause after the 5th would be longer than any before it (8 s): none comes */
  await new Promise((r) => setTimeout(r, 9000))
  const tries = await all.p.evaluate(() => { window.__failReads = 0; return window.__reads })
  const before = await all.p.$(ROW)
  await all.p.evaluate(() => window.dispatchEvent(new Event('online')))
  const back = await rowText(all.p)
  ok(`6 ${W}: every try fails: 5 reads and no more, then "online" brings the row`, tries === 5 && before === null && back === '0 in progress of 3 issues', { tries, back })
  await all.close()
}

async function groups(browser, base, W) {
  const his = await newPage(browser, W, { due: HIS, live: 1 })
  await openTopic(his.p, base, TOPIC)
  const line = await rowText(his.p)
  const box = await lineBox(his.p)
  await shot(his.p, `his-folded-${W}`)
  const chips = await chipsOf(his.p)
  const g = await groupsOf(his.p)
  await shot(his.p, `his-unfolded-${W}`)
  ok(`9 ${W}: 1 in progress and 8 archived: the line says so on one line, opened In progress 1 and Done 8`,
    line === '1 in progress of 9 issues' && fits(box) && g.map((x) => x.head).join() === 'In progress 1,Done 8' && g.every((x) => x.seen) &&
    g[0].keys.join() === 'SPL-2' && g[1].keys.length === 8 && chips.filter((c) => / Archived$/.test(c.text)).length === 8, { line, box, g })
  ok(`8 ${W}: no page errors with groups`, his.errors.length === 0, his.errors)
  await his.close()

  const every = await newPage(browser, W, { due: EVERY, live: 8 })
  await openTopic(every.p, base, TOPIC)
  const all = await rowText(every.p)
  await chipsOf(every.p)
  const e = await groupsOf(every.p)
  await shot(every.p, `every-unfolded-${W}`)
  /* the hub's order inside a group is not this row's: compare the sets */
  const sets = e.map((x) => `${x.head}: ${[...x.keys].sort((a, b) => a.length - b.length || a.localeCompare(b)).join(' ')}`)
  ok(`10 ${W}: every status in its group, the groups in their order, the counts add up`, all === '1 in progress of 10 issues' &&
    sets.join('; ') === 'In progress 1: SPL-4; Not finished 5: SPL-3 SPL-6 SPL-7 SPL-8 SPL-9; Done 4: SPL-2 SPL-5 SPL-10 SPL-11', { all, sets })
  await every.close()

  const one = await newPage(browser, W, { due: many(1, 'wip'), live: 1 })
  await openTopic(one.p, base, TOPIC)
  const single = await rowText(one.p)
  ok(`11 ${W}: one issue: the singular`, single === '1 in progress of 1 issue', single)
  await one.close()
}

/* the locale whose folded line is the longest, by its own file */
function longestLocale() {
  const dir = new URL('../../i18n/locales/', import.meta.url)
  return readdirSync(dir).map((f) => ({ id: f.replace('.json', ''), n: JSON.parse(readFileSync(new URL(f, dir), 'utf8')).topic.issue_chips_fold.split(' | ')[1].length }))
    .sort((a, b) => b.n - a.n)[0].id
}
async function languages(browser, base, W) {
  /* FIT_LOCALES="bg el ..." measures those instead */
  for (const l of process.env.FIT_LOCALES?.split(' ') ?? [longestLocale(), 'he']) {
    const { p, close } = await newPage(browser, W, { due: many(10, 'wip'), live: 10, seed: 30 })
    await openTopic(p, base, TOPIC, l === 'en' ? '' : `/${l}`)
    const line = await rowText(p)
    const box = await lineBox(p)
    const dir = await p.evaluate(() => document.documentElement.dir || 'ltr')
    await chipsOf(p)
    const heads = (await groupsOf(p)).map((g) => g.head)
    const wide = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
    await shot(p, `lang-${l}-${W}`)
    ok(`12 ${W} ${l}: the line is one line, whole and on the screen`, line.includes('10') && line.includes('40') && fits(box) && heads.length === 2 && wide <= 0 &&
      dir === (l === 'he' ? 'rtl' : 'ltr'), { line, box, dir, heads, wide })
    await close()
  }
}

/* the row's button: aria-expanded with the chips to match, once the discussion's own row is there (`n` issues) */
const rowIs = (p, n, open) => p.waitForFunction((fold, chip, n, open) => {
  const b = document.querySelector(fold)
  return Boolean(b) && new RegExp(` of ${n} issue`).test(b.textContent) && b.getAttribute('aria-expanded') === String(open) && document.querySelectorAll(chip).length === (open ? n : 0)
}, { timeout: 8000 }, FOLD, CHIP, n, open).then(() => true).catch(() => false)
/* every frame from now on: "<n of the row> <aria-expanded>", each change once */
const record = (p) => p.evaluate((fold) => {
  window.__rowFrames = []
  if (window.__rowTick) return
  window.__rowTick = () => {
    const b = document.querySelector(fold)
    const f = b ? `${/ of (\d+) issue/.exec(b.textContent)?.[1]} ${b.getAttribute('aria-expanded')}` : 'none'
    if (window.__rowFrames.at(-1) !== f) window.__rowFrames.push(f)
    requestAnimationFrame(window.__rowTick)
  }
  window.__rowTick()
}, FOLD)
const frames = (p) => p.evaluate(() => window.__rowFrames)
const push = (p, id) => p.evaluate((to) => { void document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to) }, `/channel/lobby?topic=${id}`)
const storedChoice = (p) => p.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith('spool.issue-chips-open')))

/* A has 3 issues, B has 1: the count says whose row is drawn */
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const CARD = `article[data-task-id="${B}"]`
/* out of the pane as a person goes: the X, on a phone Back (SPL-989) */
const LEAVE = (W) => (W > 820 ? '[data-test=topic-pane-close]' : '[data-test=topic-section] [data-testid=mobile-back]')
/* a click on B's card in the list, as soon as a finger could reach it */
const clickCard = (p) => p.waitForFunction((sel) => {
  const card = document.querySelector(sel)
  const r = card?.getBoundingClientRect()
  const hit = r && document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)
  if (!hit || !card.contains(hit)) return false
  hit.click()
  return true
}, { timeout: 8000 }, CARD).then(() => true).catch(() => false)

/* B is on screen: closed and opened again; then the same at once, the click
   made while the address still drops ?topic= (held until the click is in) */
async function closedAndOpenedAgain(p, W, openRow) {
  const opened = await openRow(1)
  await p.click(LEAVE(W))
  await p.waitForFunction((row) => !document.querySelector(row), { timeout: 8000 }, ROW)
  await record(p)
  const clicked = await clickCard(p)
  const again = await rowIs(p, 1, false)
  const seen = await frames(p)
  ok(`13 ${W}: the pane closed and the same discussion opened again: closed`, opened && clicked && again && !seen.includes('1 true'), { opened, clicked, again, seen })

  await p.evaluate(() => {
    const { $router } = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
    window.__drop = { held: 0, ended: 0 }
    const off = $router.beforeEach((to) => {
      if (to.query.topic) return
      window.__drop.held++
      return new Promise((go) => { window.__drop.go = go })
    })
    const offAfter = $router.afterEach((to) => {
      if (to.query.topic) return
      window.__drop.ended++
      off()
      offAfter()
    })
  })
  await p.click(LEAVE(W))
  const held = await p.waitForFunction(() => window.__drop.held === 1, { timeout: 8000 }).then(() => true).catch(() => false)
  const clickedAtOnce = await clickCard(p)
  await p.evaluate(() => window.__drop.go?.())
  await p.waitForFunction(() => window.__drop.ended === 1, { timeout: 8000 }).catch(() => {})
  await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
  const stays = await rowIs(p, 1, false)
  const address = await p.evaluate(() => new URLSearchParams(location.search).get('topic'))
  ok(`18 ${W}: closed and opened again at once: the pane stays, the row closed, the address names it`, held && clickedAtOnce && stays && address === B, { held, clickedAtOnce, stays, address })
}

async function closedOnOpen(browser, base, W) {
  const { p, errors, close } = await newPage(browser, W)
  await p.goto(`${base}/channel/lobby?topic=${TOPIC}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const openRow = async (n) => (await rowIs(p, n, false)) && (await p.click(FOLD), await rowIs(p, n, true))
  /* open the row of the discussion on screen, go on by `move`: the next one's row is closed and was never drawn open */
  const step = async (name, from, to, move) => {
    const opened = await openRow(from)
    await record(p)
    await move()
    const closed = await rowIs(p, to, false)
    const seen = await frames(p)
    ok(`13 ${W}: ${name}: the row is closed, never drawn open`, opened && closed && !seen.includes(`${to} true`), { opened, closed, seen })
    /* from here each step stands alone */
    if (!closed && (await p.$eval(FOLD, (b) => b.getAttribute('aria-expanded')).catch(() => '')) === 'true') await p.click(FOLD)
  }
  await step('from A to B by a link', 3, 1, () => push(p, B))
  await step('back to A by a link', 1, 3, () => push(p, TOPIC))
  await step('Back to B', 3, 1, () => p.goBack())
  await step('Forward to A', 1, 3, () => p.goForward())
  await step('B, A and B opened fast one after the other', 3, 1, async () => { for (const id of [B, TOPIC, B]) await push(p, id) })
  await closedAndOpenedAgain(p, W, openRow)
  ok(`8 ${W}: no page errors going from one to the other`, errors.length === 0, errors)
  await close()
}

async function staysAsSet(browser, base, W) {
  const { p, close } = await newPage(browser, W)
  await p.goto(`${base}/channel/lobby?topic=${TOPIC}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await rowIs(p, 3, false)
  await p.focus(FOLD)
  const keys = []
  for (const [key, open] of [['Enter', true], ['Enter', false], ['Space', true], ['Space', false]]) {
    await p.keyboard.press(key)
    keys.push(await rowIs(p, 3, open))
  }
  ok(`15 ${W}: Enter and Space open and close the row, aria-expanded says which`, keys.every(Boolean), keys)
  await p.click(FOLD)
  await rowIs(p, 3, true)
  await record(p)
  const text = `a line sent at ${W}`
  await p.type('form.composer.omnibox--global textarea', text)
  await p.click('form.composer.omnibox--global [data-testid=send]')
  const sent = await p.waitForFunction((text) => document.querySelector('[data-test=topic-section] .feed-body')?.textContent.includes(text), { timeout: 8000 }, text).then(() => true).catch(() => false)
  await p.evaluate(() => {
    window.dispatchEvent(new Event('offline'))
    window.dispatchEvent(new Event('online'))
    for (const state of ['hidden', 'visible']) {
      Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => state })
      document.dispatchEvent(new Event('visibilitychange'))
    }
  })
  await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
  const seen = await frames(p)
  ok(`14 ${W}: a message, the connection back and the tab shown again leave the opened row open`, sent && seen.join() === '3 true' && await rowIs(p, 3, true), { sent, seen })
  ok(`17 ${W}: nothing is stored`, (await storedChoice(p)).length === 0, await storedChoice(p))
  await close()
}

async function closedOnReload(browser, base, W) {
  const { p, close } = await newPage(browser, W)
  await p.goto(`${base}/channel/lobby?topic=${TOPIC}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await rowIs(p, 3, false)
  await p.click(FOLD)
  const opened = await rowIs(p, 3, true)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const closed = await rowIs(p, 3, false)
  ok(`16 ${W}: a reload: closed`, opened && closed, { opened, closed })
  await close()
  for (const path of [`/channel/lobby?topic=${TOPIC}`, `/t/${TOPIC}`]) {
    const old = await newPage(browser, W)
    await old.p.evaluateOnNewDocument((fold) => {
      try { for (const who of ['HUM-1', 'dev@example.com', 'in']) localStorage.setItem(`spool.issue-chips-open.${who}`, 'true') } catch { /* private mode */ }
      window.__rowFrames = []
      const tick = () => {
        const e = document.querySelector(fold)?.getAttribute('aria-expanded')
        if (e && window.__rowFrames.at(-1) !== e) window.__rowFrames.push(e)
        requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    }, FOLD)
    await old.p.goto(`${base}${path}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    const shut = await rowIs(old.p, 3, false)
    const seen = await frames(old.p)
    ok(`16 ${W}: ${path.split(/[?/]/)[1]}: the stored "open" of an older version: closed, never drawn open`, shut && seen.join() === 'false', { shut, seen })
    await old.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  for (const W of WIDTHS) {
    console.log(`-- ${W} px`)
    await archivedRow(browser, server.base, W)
    await manyIssues(browser, server.base, W)
    await failedReads(browser, server.base, W)
    await groups(browser, server.base, W)
    await closedOnOpen(browser, server.base, W)
    await staysAsSet(browser, server.base, W)
    await closedOnReload(browser, server.base, W)
    if (W < 821) await languages(browser, server.base, W)
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(`\n${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
