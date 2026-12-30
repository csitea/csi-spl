// (owner, prd t1 topics 95adf832 + fd1e5be4, 2026-09-28): on a
// phone "the text content of the cards must not be more than 6 px from the
// left edge of the screen, and likewise no more than 6 px from the right",
// "like the max amount of the screen area must be used", and the header row
// ("the avatar ... the whole row") moves left with it.
//
// Per surface (lobby, channel, topic pane, topic page, DM, issue comments)
// and width it measures, from element rects, every visible card:
//   text: the .msg-body content box - its left edge and its gap to the right
//         window edge (a line wraps inside that box, so it is the text's reach)
//   head: the avatar's left edge, and how many lines the header takes
// Phones (360, 390, 820): text left and right gap 8..10 (the owner: 6 was "a
// bit too much", 1 mm more), the
// avatar at the same inset, no sideways scroll, one header line from 390 px.
// SPL-9686 (owner, t1 8359ccff, msg 5ee7ac63): an opening card has its
// priority label under the avatar, so its text starts right of that label; a
// reply, which has none, keeps the 8..10. SPL-10192 (owner, t1 ca30bb92, msg
// e01b4ba9: "two times narrower than now"): 15 px further in, was 40, so 25 px
// from the screen edge, was 50; the same for text, a wide table, a file and
// the clip, and the avatar and the header line stay where they were.
// Desktop (1440): unchanged - text starts right of the avatar column.
//
// The header's line count is a width sum, so it is measured in ONE font
// (MEASURE_FONT, Arial metrics - the stand-in for a phone's system face).
// The WUI ships no webfont: its stack falls through to the runner's
// fontconfig default, Noto Sans on one CI box and DejaVu Sans on another,
// and DejaVu put the 390 px channel header on 2 lines on every sat-spl-*
// run and 1 on every other (n=15, 2026-10-03). A runner without the font
// fails that check by name instead of reading a wrong line count.
//
//   pnpm run test:e2e card-edge-inset
//   BASE_URL=<generated bundle> pnpm run test:e2e card-edge-inset
//   MEASURE=1 ... prints the numbers without asserting
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const MEASURE = !!process.env.MEASURE
/* 6 px was "a bit too much" live (fd1e5be4): 10 px, about 1 mm more */
const MIN = 8
const MAX = 10
/* the strip where the priority label stands (SPL-10192: half of 10 + 40, less the 10) */
const LABEL_COL = 15
/* the header line starts right of the avatar and its gap */
const AVATAR_COL = 40
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const LOBBY_TASK = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const SURFACES = [
  ['lobby', '/lobby'],
  ['channel', '/channel/lobby'],
  ['topic pane', `/channel/lobby?topic=${TASK}`],
  ['topic page', `/t/${LOBBY_TASK}`],
  /* the mock has no DM lines and no issue comments: measured when present,
     proved live (tests/e2e/card-edge-inset-live.proof.mjs) */
  ['dm', '/dm/CLE-07%40box-a', 'optional'],
  ['issue comments', '/issues', 'issue'],
]
const WIDTHS = [[360, 740], [390, 844], [820, 1180], [1440, 900]]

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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/* every CI box has it (fonts-liberation); a phone draws SF / Roboto, never DejaVu */
const MEASURE_FONT = process.env.MEASURE_FONT || 'Liberation Sans'

/** Pins the UI stack to MEASURE_FONT; returns the faces Chrome drew a header name in. */
async function pinFont(page) {
  await page.addStyleTag({ content: `:root:root { --font-stack: "${MEASURE_FONT}", sans-serif !important; }` })
  await sleep(100)
  /* the first author on screen (a phone keeps hidden cards behind the topic pane) */
  const marked = await page.evaluate(() => {
    const el = [...document.querySelectorAll('article.msg[data-msg-id] .msg-meta .msg-author')].find((a) => {
      const r = a.getBoundingClientRect()
      return a.getClientRects().length && r.width > 0 && r.bottom > 0 && r.top < innerHeight
    })
    el?.setAttribute('data-measure-font', '')
    return !!el
  })
  if (!marked) return null
  const cdp = await page.createCDPSession()
  try {
    await cdp.send('DOM.enable')
    await cdp.send('CSS.enable')
    const { root } = await cdp.send('DOM.getDocument')
    const { nodeId } = await cdp.send('DOM.querySelector', { nodeId: root.nodeId, selector: '[data-measure-font]' })
    if (!nodeId) return null
    const { fonts } = await cdp.send('CSS.getPlatformFontsForNode', { nodeId })
    return fonts.map((f) => f.familyName)
  } finally {
    await cdp.detach()
  }
}

/** every visible card: its text box and header, against the window edges.
 *  Left is measured from the card's own pane (SPL-2145: a tablet's channel
 *  strip sits left of it; on a phone the pane starts at the screen edge). */
function edges(page) {
  return page.evaluate(() => {
    const vw = document.documentElement.clientWidth
    const px = (el, p) => parseFloat(getComputedStyle(el)[p]) || 0
    const cards = [...document.querySelectorAll('article.msg[data-msg-id]')].filter((el) => {
      const r = el.getBoundingClientRect()
      return el.getClientRects().length && r.width > 0 && r.bottom > 0 && r.top < innerHeight
    })
    return {
      vw,
      scrollW: document.scrollingElement.scrollWidth,
      cards: cards.map((a) => {
        const body = a.querySelector('.msg-body')
        const b = body && body.getBoundingClientRect()
        const av = a.querySelector(':scope > .avatar')
        const edge = a.closest('.spool-main, .topic')?.getBoundingClientRect().left || 0
        const meta = a.querySelector('.msg-meta')
        const items = meta ? [...meta.children].flatMap((el) => (getComputedStyle(el).display === 'contents' ? [...el.children] : [el])) : []
        const name = items.find((el) => el.getClientRects().length)
        /* everything under the header, as drawn: the text, files, clip, grip, and a table in the text */
        const parts = [...a.querySelectorAll('.msg-main > :not(.msg-meta), .msg-body table')].map((el) => el.getBoundingClientRect()).filter((r) => r.width > 0 && r.height > 0)
        const mids = items.filter((el) => !el.classList.contains('msg-reactions') && el.getClientRects().length)
          .map((el) => { const r = el.getBoundingClientRect(); return r.top + r.height / 2 })
        return {
          id: a.getAttribute('data-msg-id'),
          label: Boolean(a.querySelector('[data-testid=topic-priority-badge]')),
          textL: b ? Math.round((b.left - edge + px(body, 'paddingLeft') + px(body, 'borderLeftWidth')) * 10) / 10 : null,
          textR: b ? Math.round((vw - (b.right - px(body, 'paddingRight') - px(body, 'borderRightWidth'))) * 10) / 10 : null,
          avatarL: av ? Math.round((av.getBoundingClientRect().left - edge) * 10) / 10 : null,
          nameL: name ? Math.round((name.getBoundingClientRect().left - edge) * 10) / 10 : null,
          partsL: parts.map((r) => Math.round((r.left - edge) * 10) / 10),
          table: Boolean(a.querySelector('.msg-body table')),
          avatarW: av ? Math.round(av.getBoundingClientRect().width * 10) / 10 : null,
          headRows: mids.length ? 1 + mids.filter((m, i) => i > 0 && m - mids[0] > 12).length : 0,
        }
      }).filter((c) => c.textL != null),
    }
  })
}

/* a reply in the open discussion: a card with no priority label */
const REPLY = { v: 1, msg_id: '96869686-9686-4968-8968-968696869699', task_id: TASK, ts: new Date().toISOString(), from: 'CLE-07', from_box: 'box-a', to: '@channel', kind: 'note', body: 'a reply', channel: 'lobby', parent_task_id: null, is_parent: 0, files: [] }
/* an opening card with a table wider than a phone and a file */
const WIDE = { ...REPLY, msg_id: '96869686-9686-4968-8968-968696869698', task_id: '96869686-9686-4968-8968-968696869698', is_parent: 1, body: `a wide table\n\n| ${Array.from({ length: 9 }, (_, i) => `column ${i}`).join(' | ')} |\n|${'---|'.repeat(9)}\n| ${Array.from({ length: 9 }, (_, i) => `a value ${i}`).join(' | ')} |\n`, files: [{ file_id: 'a'.repeat(64), name: 'notes.txt', size: 12, mime: 'text/plain' }] }
let replies = 0
let tables = 0
const server = await startServer()
const browser = await launch()
let failed = false
try {
  for (const [w, h] of WIDTHS) {
    const phone = w <= 820
    const page = await browser.newPage()
    await page.evaluateOnNewDocument((m) => { try { localStorage.setItem('spool.mock.extra-messages', JSON.stringify(m)) } catch { /* about:blank */ } }, [REPLY, WIDE])
    await page.setViewport({ width: w, height: h, hasTouch: phone, isMobile: phone })
    for (const [name, path, open] of SURFACES) {
      await page.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
      await page.waitForSelector('article.msg[data-msg-id]', { timeout: open ? 3000 : 15000 }).catch(() => {})
      await sleep(600)
      if (open === 'issue') {
        /* the first issue with a comment: its detail holds the comment cards */
        const rows = await page.$$('[data-test=issues-row]')
        for (const row of rows) {
          await (await row.$('.issues-c-key') ?? row).click().catch(() => {})
          await sleep(500)
          if (await page.$('article.msg[data-test=issues-comment]')) break
        }
      }
      const faces = await pinFont(page)
      const f = await edges(page)
      const tag = `${w}px ${name}`
      if (faces) ok(`${tag}: the header is drawn in ${MEASURE_FONT}`, faces.includes(MEASURE_FONT), faces)
      if (!f.cards.length) {
        if (open) console.log(`  --   ${tag}: no card in the mock (measured live)`)
        else ok(`${tag}: a card with text is on screen`, false, f)
        continue
      }
      const worstL = Math.max(...f.cards.map((c) => c.textL))
      const minL = Math.min(...f.cards.map((c) => c.textL))
      const worstR = Math.max(...f.cards.map((c) => c.textR))
      const minR = Math.min(...f.cards.map((c) => c.textR))
      const avatars = f.cards.map((c) => c.avatarL).filter((x) => x != null)
      const rows = Math.max(...f.cards.map((c) => c.headRows))
      const ev = { cards: f.cards.length, textL: [minL, worstL], textR: [minR, worstR], labelL: [...new Set(f.cards.filter((c) => c.label).map((c) => c.textL))], plainL: [...new Set(f.cards.filter((c) => !c.label).map((c) => c.textL))], avatarL: avatars.length ? [Math.min(...avatars), Math.max(...avatars)] : null, headRows: rows, scrollW: f.scrollW, vw: f.vw }
      if (MEASURE) { console.log(`  ${tag} ${JSON.stringify(ev)}`); continue }
      if (phone) {
        replies += f.cards.filter((c) => !c.label).length
        ok(`${tag}: card text ${MIN}..${MAX}px from the left edge, an opening card's right of its label's column`,
          f.cards.every((c) => { const l = c.textL - (c.label ? LABEL_COL : 0); return l >= MIN && l <= MAX }), ev)
        tables += f.cards.filter((c) => c.label && c.table).length
        ok(`${tag}: a table, a file and the clip start where the text does`,
          f.cards.every((c) => c.partsL.every((l) => Math.abs(l - c.textL) <= 1.5)), f.cards.filter((c) => c.partsL.some((l) => Math.abs(l - c.textL) > 1.5)))
        ok(`${tag}: the avatar is 32 px wide, on a card with a label and on a reply`, f.cards.every((c) => c.avatarW == null || Math.abs(c.avatarW - 32) <= 0.5), f.cards.map((c) => [c.label, c.avatarW]))
        ok(`${tag}: the header line starts right of the avatar, on every card`,
          f.cards.every((c) => c.nameL == null || c.avatarL == null || Math.abs(c.nameL - c.avatarL - AVATAR_COL) <= 1.5), f.cards.map((c) => [c.avatarL, c.nameL]))
        ok(`${tag}: card text ${MIN}..${MAX}px from the right edge`, minR >= MIN && worstR <= MAX, ev)
        ok(`${tag}: the avatar sits at the text inset`, avatars.every((x) => x >= MIN && x <= MAX), ev.avatarL)
        /* at 360 a sender -> recipient card with "via terminal" and a
           replies button needs ~324 px of a 308 px header: it may take a
           second line there; from 390 (the owner's phone) every header is one */
        if (w >= 390) ok(`${tag}: the header is one line`, rows === 1, rows)
        else console.log(`  --   ${tag}: header lines ${rows}`)
        ok(`${tag}: no sideways scroll`, f.scrollW <= f.vw, [f.scrollW, f.vw])
      } else {
        /* desktop keeps the avatar column: the text starts right of it */
        ok(`${tag}: desktop text keeps the avatar column`, f.cards.every((c) => c.avatarL == null || c.textL > c.avatarL + 30), ev)
      }
    }
    await page.close()
  }
  if (!MEASURE) {
    ok('a reply (no label) was measured on a phone', replies > 0, replies)
    ok('an opening card with a wide table was measured on a phone', tables > 0, tables)
  }
} catch (e) {
  failed = true
  console.error(e)
} finally {
  await browser.close()
  await server.stop()
}
const bad = results.filter((r) => !r.ok)
console.log(`\ncard-edge-inset: ${results.length - bad.length}/${results.length} passed`)
process.exit(failed || bad.length ? 1 : 0)
