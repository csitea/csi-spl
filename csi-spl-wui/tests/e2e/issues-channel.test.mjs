// SPL-9232 (owner HUM-10, t1 d32137c3: 9b835e0a, a86d39f1, d649bfbd,
// 191868d8; spec 039 "The default #issues channel", hub SPL-9231): a default
// #issues channel where each issue's "<KEY> <title>" opens its own topic and
// the issue's comments are that topic's discussion, the same data in both
// places, each linked to the other.
//
// Two pages of one browser on the mock tenant, at 1440 and at 390 px:
//   P1 #issues is in the channel list with the default channels
//   P2 the jumps, each a real link:
//      a  the opening line of the issue's card in #issues opens the issue
//      b  the topic pane's title opens the issue
//      c  the row (desktop) / card (phone) link in Issues opens the topic
//      d  the open issue's link opens the topic
//      and Back returns to where the jump started
//   P2c also (SPL-9416): in the list the link is the discussion icon alone, its
//      words the tooltip and the accessible name, 24 px (row) / 44 px (card);
//      an archived row carries it too; Enter on it opens the topic
//   P2d also (SPL-9792): in the open issue the link is the same icon, 32 px and
//      first of the header's buttons on a computer, 44 px in the row under the
//      bar on a phone, its glyph as big as its neighbours'; an archived issue
//      has it, a new one not yet saved has none; 390 and 360 px with a 4-digit
//      key, left to right and right to left: nothing wraps, is cut or overlaps
//   P2e (SPL-9416) on a phone card the link's box touches neither the title nor
//      a tag: 390 and 360 px, left to right and right to left, with one line of
//      tags, many tags, a long title and no tag
//   P3 live, both ways, no reload: a comment in the issue shows in the open
//      topic, a reply in the topic shows in the issue, an emoji in one shows
//      in the other, and a rename changes the topic's opening line
//   P6 the channel's + opens the new-issue form, never a new topic
// Screenshots, light and dark, at both widths, go to SHOTS (default: none).
//
// CONTROL: on origin/master there is no #issues row and no link, so P1, P2
// and P3 fail.
//
// Run:
//   node tests/e2e/issues-channel.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/issues-channel.test.mjs   # what CI does
import { createRequire } from 'node:module'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
/* one seeded mock issue, the same in every tab (localStorage
   spool.mock.issues-seed = 1, createMockIssues): SPL-2 "mock issue 1"; a
   mock issue's task id is 00000000-0000-4000-8000-<n, 12 digits> */
const KEY = 'SPL-2'
const TASK = '00000000-0000-4000-8000-000000000002'
const OPENING = '[data-test=issue-opening-link]'
const HEAD_LINK = '[data-test=topic-heading-issue-link]'
const TOPIC_LINK = '[data-test=issue-topic-link]'
const COMMENT = '[data-test=issues-comment]'
const INPUT = '[data-test=issues-comment-input]'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const until = (p, fn, arg, ms = 8000) => p.waitForFunction(fn, { timeout: ms, polling: 200 }, arg).then(() => true).catch(() => false)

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
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function page(browser, w, errors) {
  const p = await browser.newPage()
  await p.evaluateOnNewDocument(() => { try { localStorage.setItem('spool.mock.issues-seed', '1') } catch { /* no storage */ } })
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  if (process.env.E2E_VERBOSE_CONSOLE) p.on('console', (m) => { if (m.type() === 'error' || m.type() === 'warn') console.log('    console', m.type(), m.text().slice(0, 300)) })
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width: w, height: w > 600 ? 900 : 844, isMobile: w <= 600, hasTouch: w <= 600 })
  return p
}

/* a goto that a client-side redirect of the page before it aborts is tried once more */
async function nav(p, url) {
  try {
    await p.goto(url, { waitUntil: 'load', timeout: NAV })
  } catch (e) {
    if (!/ERR_ABORTED/.test(String(e))) throw e
    await sleep(500)
    await p.goto(url, { waitUntil: 'load', timeout: NAV })
  }
}

/* Back returns to where the jump started: one Back above 820 px; on a phone
   Back pops one level of the stack (useMobileStack, SPL-989: 3 -> 2 -> 1), so
   it may take up to three. Answers the number of Backs, 0 = never. */
async function backTo(p, fn, arg, phone) {
  for (let n = 1; n <= (phone ? 3 : 1); n++) {
    await p.goBack({ waitUntil: 'load' }).catch(() => {})
    if (await until(p, fn, arg, 3000)) return n
  }
  return 0
}

const path = (p) => p.evaluate(() => location.pathname.replace(/^\/[a-z]{2}(?=\/)/, '') + location.search)
const visible = (sel) => {
  const el = document.querySelector(sel)
  if (!el) return false
  const r = el.getBoundingClientRect()
  return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'
}

async function shot(p, name) {
  if (!SHOTS) return
  mkdirSync(SHOTS, { recursive: true })
  for (const scheme of ['light', 'dark']) {
    await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: scheme }])
    await p.evaluate((s) => { document.documentElement.dataset.theme = s }, scheme).catch(() => {})
    await sleep(250)
    await p.screenshot({ path: join(SHOTS, `${name}-${scheme}.png`) })
  }
  await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }])
  await p.evaluate(() => { delete document.documentElement.dataset.theme }).catch(() => {})
}

/** open the issue's topic in #issues by its link and wait for the opening card */
async function openTopic(p, base) {
  await nav(p, `${base}/channel/issues?topic=${TASK}`)
  return until(p, (sel) => !!document.querySelector(sel), `[data-test=topic-section] ${OPENING}`, NAV)
}

async function openIssue(p, base) {
  await nav(p, `${base}/issues?issue=${KEY}`)
  return until(p, (sel) => !!document.querySelector(sel), INPUT, NAV)
}

async function p1(p, base, tag) {
  await nav(p, `${base}/`)
  const listed = await until(p, () => !!document.querySelector('a.nav-item[data-key="issues"]'), null, NAV)
  const seen = listed && await p.evaluate(visible, 'a.nav-item[data-key="issues"]')
  const lobby = await p.evaluate(() => !!document.querySelector('a.nav-item[data-key="lobby"]'))
  ok(`${tag} P1 #issues is in the channel list with the default channels`, Boolean(seen && lobby), { listed, seen, lobby })
  await shot(p, `issues-channel-list-${tag}`)
}

/* SPL-9416: what the list's link to an issue's discussion shows and says */
const linkLook = (p, key, within = '') => p.evaluate((sel) => {
  const a = [...document.querySelectorAll(sel)].find((x) => x.getBoundingClientRect().width > 0)
  if (!a) return null
  const r = a.getBoundingClientRect()
  return { text: a.innerText.trim(), icon: a.querySelector('svg')?.dataset.icon, aria: a.getAttribute('aria-label'), title: a.title, w: Math.round(r.width), h: Math.round(r.height), glyph: Math.round(a.querySelector('svg')?.getBoundingClientRect().width || 0) }
}, `${within} ${TOPIC_LINK}[data-issue-key="${key}"]`)
const iconOnly = (l, key, min) => Boolean(l && l.text === '' && l.icon === 'messages'
  && l.aria === `Open the discussion of ${key} in #issues` && l.title === l.aria && l.w >= min && l.h >= min)

/* SPL-9792: the open issue, a computer's dialog or a phone's full screen */
const DIALOG = '[data-testid=ui-dialog]'
const ASIDE = 'aside.issues-detail'
/* the link in a computer's header: 32 x 32 px, first of the buttons, the glyph as big as theirs */
async function headerLink(p, key) {
  const look = await linkLook(p, key, DIALOG)
  const next = await p.evaluate((sel) => {
    const link = document.querySelector(sel)
    const btn = link?.parentElement?.querySelector('button')
    if (!btn) return null
    const a = link.getBoundingClientRect(), b = btn.getBoundingClientRect()
    return { first: link.parentElement.firstElementChild === link, before: a.right <= b.left, level: Math.abs(a.top - b.top) < 1, glyph: Math.round(btn.querySelector('svg').getBoundingClientRect().width) }
  }, `${DIALOG} ${TOPIC_LINK}`)
  return { pass: iconOnly(look, key, 32) && look.w === 32 && look.h === 32 && Boolean(next?.first && next.before && next.level) && next.glyph === look.glyph, look, next }
}

/* SPL-9416: the desktop list by keyboard, then an archived row */
async function listLinkMore(p, base) {
  const link = `${TOPIC_LINK}[data-issue-key="${KEY}"]`
  await nav(p, `${base}/issues`)
  await until(p, (sel) => !!document.querySelector(sel), link, NAV)
  await p.keyboard.press('Tab')
  await p.focus(link)
  const ring = await p.$eval(link, (a) => a.matches(':focus-visible') && getComputedStyle(a).outlineStyle !== 'none')
  await p.keyboard.press('Enter')
  const opened = await until(p, (t) => location.pathname.endsWith('/channel/issues') && location.search.includes(`topic=${t}`), TASK)
  ok('1440 P2c by keyboard: a visible focus ring, Enter opens the topic', ring && opened, { ring, at: await path(p) })

  /* archived rows are listed per epic (SPL-7077), the owner's own view: file one there, archive it */
  await nav(p, `${base}/issues?epic=SPL-1&view=list`)
  await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV })
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', 'an archived issue')
  await p.keyboard.press('Enter')
  const key = await p.waitForFunction(() => [...document.querySelectorAll('[data-test=issues-row]')]
    .find((x) => x.querySelector('.issues-title')?.textContent.trim() === 'an archived issue')?.dataset.key, { timeout: 8000 }).then((h) => h.jsonValue())
  const row = `[data-test=issues-row][data-key="${key}"]`
  await p.click(row, { button: 'right' })
  for (const sel of ['[data-test=issues-ctxmenu-archive]', '[data-testid=issues-cascade-confirm]']) {
    await p.waitForSelector(sel, { visible: true, timeout: 5000 })
    await p.click(sel)
  }
  const arch = `${row}[data-archived="true"] ${TOPIC_LINK}`
  const shown = await until(p, (sel) => !!document.querySelector(sel), arch)
  await shot(p, 'issues-list-topic-link-archived-1440')
  const look = await linkLook(p, key)
  const href = shown ? await p.$eval(arch, (a) => a.getAttribute('href') || '') : ''
  ok('1440 P2c an archived row shows the same icon link', shown && iconOnly(look, key, 24) && href.includes('/channel/issues?topic='), { shown, look, href })

  await p.click(`${row} .issues-c-key`)
  await until(p, (sel) => !!document.querySelector(sel), `${DIALOG} ${TOPIC_LINK}`)
  const open = await headerLink(p, key)
  ok('1440 P2d an archived issue, opened, shows the icon link too', open.pass, open)
}

/* SPL-9792 P2d: a phone's open issue. The key has 4 digits, as on prd: a
   1-digit key hides a bar too wide for it. The mock takes an issue another tab wrote. */
const LONG_KEY = 'SPL-9230'
const LONG_TASK = '00000000-0000-4000-8000-000000009230'
const phoneIssue = (p) => p.evaluate((aside, sel) => {
  const box = (el) => { const r = el.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width } }
  const root = document.querySelector(aside)
  const link = root?.querySelector(sel)
  const head = root?.querySelector('header')
  if (!link || !head) return null
  const a = box(link)
  /* SPL-9793: Back leads the title's bar, a row of its own over these buttons */
  const all = [...head.querySelectorAll('button')].filter((b) => b.offsetParent)
  const btns = all.filter((b) => !b.closest('.topic-head__bar'))
  const others = [...btns, head.querySelector('[data-test=issues-detail-key]'), root.querySelector('[data-test=issues-detail-title]')]
  const hit = document.elementFromPoint((a.l + a.r) / 2, (a.t + a.b) / 2)
  return {
    backs: all.filter((b) => b.matches('[data-test=issues-detail-back]')).map((b) => Boolean(b.closest('.topic-head__bar'))),
    buttons: btns.length,
    rows: new Set(btns.map((b) => Math.round(box(b).t))).size,
    onScreen: [link, ...others].every((el) => box(el).l >= 0 && box(el).r <= innerWidth),
    hits: others.filter((el) => { const o = box(el); return o.l < a.r - 0.5 && o.r > a.l + 0.5 && o.t < a.b - 0.5 && o.b > a.t + 0.5 }).length,
    clear: Boolean(hit && link.contains(hit)),
    /* where the key over it starts; the header itself goes to the screen's edges (SPL-9841) */
    atStart: Math.abs(getComputedStyle(root).direction === 'rtl' ? box(others.at(-2)).r - a.r : a.l - box(others.at(-2)).l) < 1,
    dir: getComputedStyle(root).direction,
    xScroll: document.documentElement.scrollWidth > innerWidth,
    glyph: Math.round(box(head.querySelector('[data-test=issues-detail-copy] svg')).w),
  }
}, ASIDE, TOPIC_LINK)

async function p2dPhone(browser, base, errors) {
  for (const [w, lang, dir] of [[390, '', 'ltr'], [360, '', 'ltr'], [390, '/he', 'rtl'], [360, '/he', 'rtl']]) {
    const ctx = await browser.createBrowserContext()
    const p = await page(ctx, w, errors)
    await nav(p, `${base}${lang}/issues`)
    await until(p, (sel) => !!document.querySelector(sel), `[data-test=issues-card][data-key="${KEY}"]`, NAV)
    await p.evaluate((key, task) => {
      const now = new Date().toISOString()
      const bc = new BroadcastChannel('spool.mock.live')
      bc.postMessage({ type: 'issue', op: 'created', tab: 'e2e', issue: { key, number: Number(key.split('-')[1]), title: 'an issue with a long key', kind: 'issue', status: 'todo', priority: 3, task_id: task, created_by: 'HUM-1', updated_by: 'HUM-1', created_at: now, updated_at: now } })
      bc.close()
    }, LONG_KEY, LONG_TASK)
    const card = `[data-test=issues-card][data-key="${LONG_KEY}"]`
    await p.waitForSelector(card, { visible: true, timeout: 8000 })
    await p.click(card)
    const has = await until(p, (sel) => !!document.querySelector(sel), `${ASIDE} ${TOPIC_LINK}`)
    /* the notes probe adds the fifth button a moment later */
    await until(p, () => !!document.querySelector('aside.issues-detail [data-test=issues-detail-note]'))
    await shot(p, `issue-open-long-key-${w}-${dir}`)
    const look = await linkLook(p, LONG_KEY, ASIDE)
    const at = await phoneIssue(p)
    /* the words are the locale's own: only that they are there and name the issue */
    const named = Boolean(look && look.text === '' && look.icon === 'messages' && look.aria.includes(LONG_KEY) && look.title === look.aria)
    ok(`${w} P2d ${dir}: a 4-digit key: the icon is 44 px, on the screen, over nothing, and the bar keeps one row`, has && named && look.w === 44 && look.h === 44
      && at?.dir === dir && at.buttons === 5 && at.rows === 1 && at.onScreen && !at.hits && at.clear && at.atStart && !at.xScroll && at.glyph === look.glyph, { look, at })
    ok(`${w} P2d ${dir}: one Back, in the title's bar`, at?.backs.length === 1 && at.backs[0], { backs: at?.backs })
    if (w === 390 && !lang) {
      await p.click('[data-test=issues-detail-back]')
      await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: 5000 })
      await p.click('[data-test=issues-new]')
      const form = await until(p, (sel) => !!document.querySelector(sel), `${ASIDE} [data-test=issues-create]`)
      ok('390 P2d a new issue, not yet saved, shows no link', form && !(await p.$(`${ASIDE} ${TOPIC_LINK}`)), { form })
    }
    await ctx.close()
  }
}

/* SPL-9416 P2e: the cards the mock tenant starts with, SPL-2.. in this order */
const CORNER_CARDS = [
  { title: 'epic, reviewer and label', epic: 'SPL-1', labels: ['bug'], mine: true },
  { title: 'many tags', epic: 'SPL-1', labels: ['bug', 'needs-owner', 'regression', 'accessibility', 'phone'], mine: true },
  { title: 'a long title that fills both of its lines on a phone card and then goes on a little further, so it is cut', epic: 'SPL-1', labels: ['bug'], mine: true },
  { title: 'x'.repeat(120), labels: [], mine: true },
  { title: 'no tag', labels: [], mine: true },
]
const CORNER_REVIEWERS = { 'SPL-2': 'HUM-1', 'SPL-3': 'HUM-1', 'SPL-4': 'HUM-1' }

/* every card's link box against its title and each item of its tag row */
const cornerHits = (p) => p.evaluate((sel) => [...document.querySelectorAll('.issues-card-li')].flatMap((li) => {
  const link = li.querySelector(sel)?.getBoundingClientRect()
  const card = li.querySelector('[data-test=issues-card]')
  if (!link || !card) return []
  const parts = [li.querySelector('.issues-card__title'), ...li.querySelectorAll('.issues-card__meta > *')]
  const hits = parts.filter((el) => {
    const r = el.getBoundingClientRect()
    return r.left < link.right && r.right > link.left && r.top < link.bottom && r.bottom > link.top
  }).map((el) => (el.matches('.issues-card__title') ? 'title' : el.textContent.trim()))
  return [{ key: card.dataset.key, tags: parts.length - 1, w: Math.round(link.width), h: Math.round(link.height), hits }]
}), TOPIC_LINK)

async function p2e(browser, base, errors) {
  for (const [w, lang, dir] of [[390, '', 'ltr'], [360, '', 'ltr'], [390, '/he', 'rtl'], [360, '/he', 'rtl']]) {
    const ctx = await browser.createBrowserContext()
    const p = await page(ctx, w, errors)
    await p.evaluateOnNewDocument((due, rev) => {
      localStorage.removeItem('spool.mock.issues-seed')
      localStorage.setItem('spool.mock.issues-due', due)
      localStorage.setItem('spool.mock.issues-reviewer', rev)
    }, JSON.stringify(CORNER_CARDS), JSON.stringify(CORNER_REVIEWERS))
    await nav(p, `${base}${lang}/issues`)
    const shown = await until(p, (n) => document.querySelectorAll('.issues-card-li [data-test=issues-card]').length >= n, CORNER_CARDS.length, NAV)
    await shot(p, `issues-card-corner-${w}-${dir}`)
    const at = await p.evaluate(() => getComputedStyle(document.querySelector('.issues-cards') || document.body).direction)
    const cards = await cornerHits(p)
    /* epic, reviewer, label and the assignee: the card the review measured */
    const full = cards.find((c) => c.key === 'SPL-2')
    ok(`${w} P2e ${dir}: a card's discussion link touches neither its title nor a tag`, shown && at === dir && full?.tags === 4
      && cards.length >= CORNER_CARDS.length && cards.every((c) => c.w >= 44 && c.h >= 44 && !c.hits.length), { at, cards: cards.length, full, hits: cards.filter((c) => c.hits.length) })
    await ctx.close()
  }
}

async function p2(p, base, tag) {
  /* a: the opening line in the channel's list of topics */
  await nav(p, `${base}/channel/issues`)
  const card = `${OPENING}[data-issue-key="${KEY}"]`
  const hasCard = await until(p, (sel) => !!document.querySelector(sel), card, NAV)
  const text = hasCard ? await p.$eval(card, (a) => a.textContent.trim()) : ''
  ok(`${tag} P2 the #issues card reads "<KEY> <title>"`, text === `${KEY} mock issue 1`, { text })
  await shot(p, `issues-channel-feed-${tag}`)
  const href = hasCard ? await p.$eval(card, (a) => a.getAttribute('href') || '') : ''
  if (hasCard) await p.$eval(card, (a) => a.click())
  const landed = await until(p, (k) => location.search.includes(`issue=${k}`) && !!document.querySelector('[data-test=issues-comment-input]'), KEY)
  ok(`${tag} P2a the card's opening line is a link to the issue and opens it`, href.includes(`issue=${KEY}`) && landed, { href, at: await path(p) })
  const back = await backTo(p, () => location.pathname.endsWith('/channel/issues') && !location.search.includes('topic='), null, tag === '390')
  ok(`${tag} P2a Back returns to #issues`, back > 0, { backs: back, at: await path(p) })

  /* b: the open topic's title */
  const topicOpen = await openTopic(p, base)
  const head = topicOpen && await until(p, (sel) => !!document.querySelector(sel), HEAD_LINK)
  await shot(p, `issues-channel-topic-${tag}`)
  if (head) await p.$eval(HEAD_LINK, (a) => a.click())
  const landedB = await until(p, (k) => location.search.includes(`issue=${k}`), KEY)
  ok(`${tag} P2b the topic's title opens the issue`, Boolean(head && landedB), { topicOpen, head, at: await path(p) })
  const backB = await backTo(p, (t) => location.search.includes(`topic=${t}`), TASK, tag === '390')
  ok(`${tag} P2b Back returns to the topic`, backB > 0, { backs: backB, at: await path(p) })

  /* c: the row / card link in the Issues list */
  await nav(p, `${base}/issues`)
  const rowLink = `${TOPIC_LINK}[data-issue-key="${KEY}"]`
  const hasRow = await until(p, (sel) => {
    const a = [...document.querySelectorAll(sel)]
    return a.some((x) => { const r = x.getBoundingClientRect(); return r.width > 0 && r.height > 0 })
  }, rowLink, NAV)
  await shot(p, `issues-list-topic-link-${tag}`)
  const rowHref = hasRow ? await p.$eval(rowLink, (a) => a.getAttribute('href') || '') : ''
  const look = await linkLook(p, KEY)
  ok(`${tag} P2c in the list the link is the discussion icon alone, named for the mouse and a screen reader`, iconOnly(look, KEY, tag === '390' ? 44 : 24), look)
  /* a real click at its centre: the row or card under it must not open the issue */
  if (hasRow) await p.click(rowLink)
  const landedC = await until(p, (t) => location.search.includes(`topic=${t}`) && location.pathname.endsWith('/channel/issues'), TASK)
  ok(`${tag} P2c the Issues list links each issue to its topic, no menu`, Boolean(hasRow && landedC && rowHref.includes(TASK) && !(await path(p)).includes('issue=')), { rowHref, at: await path(p) })
  const backC = await backTo(p, () => /\/issues$/.test(location.pathname) && !location.pathname.includes('/channel/') && !location.search.includes('issue='), null, tag === '390')
  ok(`${tag} P2c Back returns to Issues`, backC > 0, { backs: backC, at: await path(p) })

  if (tag === '1440') await listLinkMore(p, base)

  /* d: the open issue's link, the same icon (SPL-9792) */
  const issueOpen = await openIssue(p, base)
  const inIssue = `${DIALOG} ${TOPIC_LINK}, ${ASIDE} ${TOPIC_LINK}`
  const hasD = issueOpen && await until(p, (sel) => !!document.querySelector(sel), inIssue)
  await shot(p, `issue-open-topic-link-${tag}`)
  if (tag === '1440') {
    const open = await headerLink(p, KEY)
    ok('1440 P2d the open issue\'s link is the icon alone, 32 px, first of the header\'s buttons', open.pass, open)
    await p.keyboard.press('Tab')
    if (hasD) await p.focus(inIssue)
    const ring = hasD && await p.$eval(inIssue, (a) => a.matches(':focus-visible') && getComputedStyle(a).outlineStyle !== 'none')
    ok('1440 P2d by keyboard the icon shows the focus ring', ring, { ring })
  } else {
    const look = await linkLook(p, KEY, ASIDE)
    ok('390 P2d the open issue\'s link is the icon alone, a 44 px target', iconOnly(look, KEY, 44) && look.w === 44 && look.h === 44, look)
  }
  if (hasD) await p.$eval(inIssue, (a) => a.click())
  const landedD = await until(p, (t) => location.search.includes(`topic=${t}`), TASK)
  ok(`${tag} P2d the open issue links to its topic`, Boolean(hasD && landedD), { issueOpen, hasD, at: await path(p) })
  const backD = await backTo(p, (k) => location.search.includes(`issue=${k}`), KEY, tag === '390')
  ok(`${tag} P2d Back returns to the issue`, backD > 0, { backs: backD, at: await path(p) })
}

/** a line typed into the composer of the open topic pane, sent on Enter */
async function replyInTopic(p, text) {
  const box = await p.evaluateHandle(() => {
    const pane = document.querySelector('[data-test=topic-section]')
    return (pane && pane.querySelector('textarea')) || document.querySelector('form.composer textarea')
  })
  const el = box.asElement()
  if (!el) return false
  await el.focus()
  await p.keyboard.type(text)
  await p.keyboard.press('Enter')
  return true
}

const topicShows = (p, text) => until(p, (t) => {
  const pane = document.querySelector('[data-test=topic-section]')
  return !!pane && pane.textContent.includes(t)
}, text)
const issueShows = (p, text) => until(p, (t) => [...document.querySelectorAll('[data-test=issues-comment]')].some((c) => c.textContent.includes(t)), text)

async function p3(browser, base, tag, errors) {
  const issue = await page(browser, tag === '1440' ? 1440 : 390, errors)
  const topic = await page(browser, tag === '1440' ? 1440 : 390, errors)
  try {
    const a = await openIssue(issue, base)
    const b = await openTopic(topic, base)
    ok(`${tag} P3 two pages: the issue in one, its topic in the other`, Boolean(a && b), { a, b, at: await path(issue) })
    if (!a) await shot(issue, `debug-p3-issue-${tag}`)

    const fromIssue = `issue comment ${tag} ${Date.now()}`
    /* a background tab is not laid out (innerText reads ''): the checks read textContent */
    await issue.bringToFront()
    await issue.focus(INPUT)
    await issue.type(INPUT, fromIssue)
    await issue.keyboard.press('Enter')
    const own = await issueShows(issue, fromIssue)
    if (!own) await shot(issue, `debug-p3-comment-${tag}`)
    ok(`${tag} P3 a comment in the issue shows live in the open topic`, own && await topicShows(topic, fromIssue), { own })

    const fromTopic = `topic reply ${tag} ${Date.now()}`
    await topic.bringToFront()
    const typed = await replyInTopic(topic, fromTopic)
    ok(`${tag} P3 a reply in the topic shows live in the issue`, typed && await issueShows(issue, fromTopic), { typed })
    await shot(topic, `issues-channel-live-topic-${tag}`)
    await shot(issue, `issues-channel-live-issue-${tag}`)

    /* an emoji on the reply, set in the issue, shows on the topic's card */
    const reacted = await issue.evaluate((t) => {
      const card = [...document.querySelectorAll('[data-test=issues-comment]')].find((c) => c.textContent.includes(t))
      const btn = card && card.querySelector('[data-testid=msg-emoji-btn]')
      if (!btn) return false
      btn.click()
      return true
    }, fromTopic)
    let picked = false
    if (reacted) {
      picked = await until(issue, () => !!document.querySelector('[data-testid=emoji-grid] button'), null, 3000)
      if (picked) await issue.$eval('[data-testid=emoji-grid] button', (x) => x.click())
    }
    const chip = picked && await until(topic, (t) => {
      const pane = document.querySelector('[data-test=topic-section]')
      const card = pane && [...pane.querySelectorAll('article[data-msg-id]')].find((c) => c.textContent.includes(t))
      return !!card && !!card.querySelector('[data-testid=msg-reaction]')
    }, fromTopic, 15000)
    ok(`${tag} P3 an emoji set in the issue shows live in the topic`, Boolean(chip), { reacted, picked })

    /* a rename of the issue changes the topic's opening line */
    const title = `renamed ${tag} ${Date.now()}`
    const renamed = await issue.evaluate((t) => {
      const el = document.querySelector('[data-test=issues-detail-title]')
      if (!el) return false
      el.focus()
      el.value = t
      el.dispatchEvent(new Event('input', { bubbles: true }))
      el.dispatchEvent(new Event('change', { bubbles: true }))
      el.blur()
      return true
    }, title)
    const opening = renamed && await until(topic, ([sel, t]) => {
      const a = document.querySelector(sel)
      return !!a && a.textContent.includes(t)
    }, [`[data-test=topic-section] ${OPENING}`, title])
    ok(`${tag} P3 a rename changes the topic's opening line live`, Boolean(opening), { renamed })
  } finally {
    await issue.close().catch(() => {})
    await topic.close().catch(() => {})
  }
}

async function p6(p, base, tag) {
  await nav(p, `${base}/channel/issues`)
  await until(p, () => !!document.querySelector('[data-test=feed-header-new-topic]'), null, NAV)
  const clicked = await p.evaluate(() => {
    const b = document.querySelector('[data-test=feed-header-new-topic]')
    if (!b) return false
    b.click()
    return true
  })
  const form = clicked && await until(p, () => location.pathname.endsWith('/issues') && !!document.querySelector('[data-test=issues-newrow-title], [data-test=issues-detail-title]'))
  ok(`${tag} P6 the #issues + opens the new-issue form`, Boolean(form), { clicked, at: await path(p) })
}

const server = await startServer()
const browser = await launch()
const errors = []
try {
  {
    const w = await browser.newPage()
    await w.goto(`${server.base}/issues`, { waitUntil: 'networkidle2', timeout: NAV }).catch(() => {})
    await sleep(300)
    await w.close()
  }
  for (const w of [1440, 390]) {
    const tag = String(w)
    console.log(`-- ${tag} px`)
    const p = await page(browser, w, errors)
    if (!process.env.E2E_ONLY_P3) {
      await p1(p, server.base, tag)
      await p2(p, server.base, tag)
      await p6(p, server.base, tag)
    }
    await p.close()
    if (tag === '390' && !process.env.E2E_ONLY_P3) {
      await p2dPhone(browser, server.base, errors)
      await p2e(browser, server.base, errors)
    }
    await p3(browser, server.base, tag, errors)
  }
} catch (e) {
  ok('harness', false, { error: String(e && e.stack || e).slice(0, 400) })
} finally {
  await browser.close().catch(() => {})
  await server.stop()
}
ok('no page error', errors.length === 0, errors.slice(0, 3))
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
