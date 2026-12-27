// SPL-9798 (owner HUM-10, t1 88cf7e74 msg 47870c33, a phone screenshot taken
// while scrolling): "add at the top the same amount of white space which is
// at the bottom of the title box when one is scrolling". On a phone the open
// topic's title box (.topic-head__bar) had 0 px above it and 4 px under it
// (main.css, header padding 0 1mm 4px).
//
// Real browser, mock tenant, a #lobby topic whose opening is a bold sentence
// longer than the 100-character title:
//
//   phone 390x844, 360x780, newest first and newest last
//     bars away (wheel down): the space above the title box equals the space
//                   under it (to the pane's list), both > 0
//     bars shown:   the same space above the box's row as under the box
//     the title shows no ** (the closing pair was cut away, SPL-9798)
//
//   BASE_URL=<generated bundle> node tests/e2e/phone-topic-title-gap.test.mjs
//   SHOT_DIR=<dir> also writes phone-topic-title-gap-<width>-<order>-<state>.png
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const TOPIC = 'e9e9e9e9-e9e9-4e9e-8e9e-e9e9e9e9e9e9'
const CARD = 'f9f9f9f9-f9f9-4f9f-8f9f-f9f9f9f9f9f9'
const BOLD = 'Goal: when a discussion gets more than 9 issues, it goes on by itself in a new discussion and the issues move with it.'
const BODY = `**${BOLD}**\n\nThe rest of the message.`
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

async function until(p, fn, ms = 15000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(150)
  }
  return false
}

async function open(browser, base, width, height, order) {
  const p = await browser.newPage()
  await p.setViewport({ width, height, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  const row = { msg_id: CARD, task_id: TOPIC, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: BODY, channel: 'lobby', is_parent: 1 }
  await p.evaluateOnNewDocument((claims, extra) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.extra-messages', extra)
    } catch { /* about:blank */ }
  }, { ...CLAIMS, message_order: order }, JSON.stringify([row]))
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, `/lobby?topic=${TOPIC}`)
  await p.waitForSelector('[data-test=topic-section] .topic-head__bar', { timeout: 15000 })
  await until(p, (t) => (document.querySelector('[data-test=topic-section] .topic-heading__text')?.textContent || '').includes(t), 15000, 'when a discussion')
  await until(p, (o) => document.querySelector('[data-test=topic-section]')?.getAttribute('data-order') === o, 8000, order)
  await sleep(500)
  return p
}

/* the title box, the boxes above and under it, and the pane's list */
const read = () => {
  const pane = document.querySelector('[data-test=topic-section]')
  const head = pane.querySelector(':scope > header')
  const bar = head.querySelector('.topic-head__bar')
  const shown = (el) => el && el.getClientRects().length && getComputedStyle(el).display !== 'none'
  const R = (el) => el.getBoundingClientRect()
  const b = R(bar)
  /* above: the nearest painted thing over the box - a sibling in the header, else the header's top, else the screen's */
  const kids = [...head.children].filter((k) => k !== bar && shown(k))
  const over = kids.map(R).filter((r) => r.bottom <= b.top + 0.5 && r.height > 0).map((r) => r.bottom)
  const top = Math.max(0, R(head).top, ...over)
  const under = kids.map(R).filter((r) => r.top >= b.bottom - 0.5 && r.height > 0).map((r) => r.top)
  const list = pane.querySelector('.feed-body')
  const listTop = list ? R(list).top : R(head).bottom
  /* the header's own line under it is not space */
  const below = Math.min(R(head).bottom - parseFloat(getComputedStyle(head).borderBottomWidth || '0'), ...under, listTop)
  const shell = document.querySelector('.spool-shell')
  return {
    hidden: shell?.getAttribute('data-mobile-strip-hidden') ?? null,
    barsAway: document.querySelector('.app-frame')?.getAttribute('data-mobile-bars-hidden') ?? null,
    above: +(b.top - top).toFixed(2),
    below: +(below - b.bottom).toFixed(2),
    barTop: +b.top.toFixed(2),
    /* the header's first painted row, from the header's top (the strip's line when the bars show) */
    firstGap: +(Math.min(...[...head.children].filter(shown).map((k) => R(k).top)) - R(head).top).toFixed(2),
    text: (bar.querySelector('.topic-heading__text')?.textContent || '').trim(),
    pane: (() => { const r = list ? R(list) : R(pane); return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + Math.min(r.height, 400) / 2) } })(),
  }
}

async function wheel(p, at, dy) {
  await p.evaluate(() => {
    const list = [...document.querySelectorAll('[data-test=topic-section] .feed-body')].find((e) => e.getClientRects().length)
    if (list && !list.querySelector('[data-e2e-pad]')) list.insertAdjacentHTML('beforeend', '<div data-e2e-pad style="height:2000px"></div>')
  })
  await p.mouse.move(at.x, at.y)
  for (let i = 0; i < 3; i++) { await p.mouse.wheel({ deltaY: dy / 3 }); await sleep(60) }
  await sleep(600)
}

const near = (a, b) => Math.abs(a - b) <= 0.5

async function main() {
  const srv = await startServer()
  const browser = await launch()
  try {
    for (const [width, height] of [[390, 844], [360, 780]]) {
      for (const order of ['newest-first', 'newest-last']) {
        const p = await open(browser, srv.base, width, height, order)
        const tag = `${width}px ${order}`
        const up = await p.evaluate(read)
        if (process.env.SHOT_DIR) await p.screenshot({ path: join(process.env.SHOT_DIR, `phone-topic-title-gap-${width}-${order}-shown.png`) })
        await wheel(p, up.pane, 600)
        const down = await p.evaluate(read)
        if (process.env.SHOT_DIR) await p.screenshot({ path: join(process.env.SHOT_DIR, `phone-topic-title-gap-${width}-${order}-away.png`) })
        console.log(`  ${tag}: bars shown above=${up.above} below=${up.below}; bars away (${down.barsAway}/${down.hidden}) above=${down.above} below=${down.below}; first row from the header top: shown ${up.firstGap}, away ${down.firstGap}`)
        check(`${tag}: the wheel down takes the bars away`, down.hidden === '1', down)
        check(`${tag}: bars away: as much space above the title box as under it, more than 0`, down.above > 0 && near(down.above, down.below), { above: down.above, below: down.below })
        check(`${tag}: bars shown: as much space above the title box's row as under the box`, up.above > 0 && near(up.above, up.below), { above: up.above, below: up.below })
        check(`${tag}: the title shows no ** left over from the cut`, !/\*\*/.test(up.text) && up.text.startsWith('Goal: when a discussion'), up.text)
        await p.close()
      }
    }
  } finally {
    await browser.close()
    await srv.stop?.()
  }
  const bad = results.filter((r) => !r.ok)
  console.log(`\n${results.length - bad.length}/${results.length} passed`)
  process.exit(bad.length ? 1 : 0)
}

main().catch((e) => { console.error(e); process.exit(1) })
