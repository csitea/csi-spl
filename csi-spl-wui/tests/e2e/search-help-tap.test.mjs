// SPL-9802 (owner HUM-10, t1 88cf7e74 msg e8c2ed6f): "All of those searches
// should be clickable." Every search the search help shows runs with one tap
// or click, on a phone (real touch) and on a computer, in both of its lists:
//  - the box shows the search, its answer replaces the help, the address has it;
//  - an entry that is only a pattern (`topic:<task id>`) runs nothing: its start
//    goes in the box with the cursor after it, the box in sight, the help open;
//  - text already in the box is replaced, never joined;
//  - Enter and Space do what a click does; each row is >= 44 px on a phone,
//    at 360 and 390 px, right to left too, with no sideways scroll.
// RED CONTROL: on 21486d688 the second list (the operators) is plain text, so
// each of its entries fails on both screens; the first list passes there.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-help-tap.test.mjs
//   HELP_LOCALES=bg,el,...   the locales measured at 360 px (default he,fi,ru)
//   SHOT_DIR=<dir>           also writes screenshots there
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const LOCALES = (process.env.HELP_LOCALES || 'he,fi,ru').split(',')
const BOX = '[data-test=top-bar-omnibox] textarea'
const PANEL = '[data-testid=search-panel]'
const HELP = `${PANEL} [data-test=search-help]`
const LISTS = { examples: `${HELP} ul:not([data-test])`, operators: `${HELP} [data-test=search-operator-help]` }
const DESKTOP = { width: 1280, height: 800 }
const PHONE = { width: 390, height: 844 }
const NARROW = { width: 360, height: 740 }

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  args: CHROME_LAUNCH_ARGS,
})
const errors = []

async function open(vp, path = '/search') {
  const p = await browser.newPage()
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
    } catch { /* opaque origin on the very first document */ }
  })
  await setPageViewport(p, vp)
  await help(p, path)
  return p
}
/** the help, freshly opened: both lists drawn, the box there and the address settled */
async function help(p, path = '/search') {
  await p.goto(server.base + path, { waitUntil: 'load', timeout: NAV_TIMEOUT })
  await p.waitForSelector(`${LISTS.operators} li`, { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForSelector(BOX, { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => !/\/search\/?$/.test(location.pathname), { timeout: NAV_TIMEOUT })
  /* the panel slides in (160 ms): its rows stand still first */
  await p.waitForFunction((sel) => document.querySelector(sel).getAnimations().length === 0, { timeout: NAV_TIMEOUT }, PANEL)
}
const entries = (p, list) => p.$$eval(`${LISTS[list]} li code`, (els) => els.map((e) => e.textContent.replace(/^\/search: /, '')))
/** the point a reader aims at: the middle of the search words, scrolled into view */
async function aim(p, list, i) {
  const at = await p.evaluate((sel, n) => {
    const el = document.querySelectorAll(`${sel} li`)[n].querySelector('code')
    el.scrollIntoView({ block: 'center' })
    const r = el.getBoundingClientRect()
    return { x: r.x + r.width / 2, y: r.y + r.height / 2 }
  }, LISTS[list], i)
  return at
}
async function press(p, how, list, i) {
  const { x, y } = await aim(p, list, i)
  if (how === 'tap') await p.touchscreen.tap(x, y)
  else await p.mouse.click(x, y)
}
const state = (p) => p.evaluate((box, panel, helpSel) => {
  const el = document.querySelector(box)
  const side = document.querySelector(panel)
  const at = el && el.getBoundingClientRect()
  return {
    box: el && el.value,
    caret: el && el === document.activeElement ? el.selectionStart : -1,
    q: side && side.dataset.q,
    url: new URL(location.href).searchParams.get('q') || '',
    help: Boolean(document.querySelector(helpSel)),
    seen: Boolean(at && document.elementFromPoint(at.x + at.width / 2, at.y + at.height / 2) === el), // nothing covers the box
    none: Boolean(side && side.querySelector('[data-test=side-search-empty]')),
    answer: Boolean(side && side.querySelector('[data-testid=left-entry], [data-test=side-search-empty]')),
  }
}, BOX, PANEL, HELP)
/** the state once it is `want`, or as it is at the cap */
async function settle(p, want, ms = 4000) {
  const end = Date.now() + ms
  let s = await state(p)
  while (!want(s) && Date.now() < end) {
    await new Promise((r) => setTimeout(r, 50))
    s = await state(p)
  }
  return { s, pass: want(s) }
}
const ran = (q) => (s) => s.box === `/search ${q}` && s.q === q && s.url === q && !s.help && s.answer
const begun = (start) => (s) => s.box === `/search ${start}` && s.caret === s.box.length && s.q === '' && s.help && s.seen
/** what a tap on this entry must do: run it, or begin it when it is a pattern */
const wantOf = (q) => (/<[^>]*>|:$/.test(q) ? begun(q.replace(/<.*$/, '')) : ran(q))
const shot = async (p, name) => { if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/${name}.png` }) }

try {
  /* 1 each entry of both lists, by touch on a phone and by mouse on a computer */
  for (const [where, vp, how] of [['phone', PHONE, 'tap'], ['computer', DESKTOP, 'click']]) {
    const p = await open(vp)
    await shot(p, `help-${where}`)
    const none = []
    for (const list of Object.keys(LISTS)) {
      await help(p)
      const all = await entries(p, list)
      ok(`${where}: the ${list} list has entries`, all.length >= 10, all.length)
      for (const [i, q] of all.entries()) {
        await help(p)
        await press(p, how, list, i)
        const { s, pass } = await settle(p, wantOf(q))
        if (s.none) none.push(q)
        ok(`${where} ${how} ${list}: ${q}`, pass, pass ? undefined : s)
      }
    }
    ok(`${where}: a search with no hit says so, and still ran`, none.length > 0, none)
    await p.close()
  }

  /* 2 Enter and Space, and a visible keyboard ring */
  {
    const p = await open(DESKTOP)
    for (const list of Object.keys(LISTS)) {
      await help(p)
      const q = (await entries(p, list))[0]
      for (const key of ['Enter', 'Space']) {
        await help(p)
        await p.keyboard.press('Tab') // the keyboard is in use, so :focus-visible draws
        const ring = await p.evaluate((sel) => {
          const el = document.querySelector(`${sel} li button`)
          if (!el) return ''
          el.focus()
          const c = getComputedStyle(el)
          return `${c.outlineStyle} ${c.outlineWidth}`
        }, LISTS[list])
        if (ring) await p.keyboard.press(key)
        const { s, pass } = await settle(p, ran(q), ring ? 4000 : 0)
        ok(`computer ${key} ${list}: ${q}, with a focus ring`, pass && /^solid [1-9]/.test(ring), pass ? ring : { ring, ...s })
      }
    }
    await p.close()
  }

  /* 3 text already in the box is replaced: by a search, and by a pattern's start */
  for (const [where, vp, how] of [['phone', PHONE, 'tap'], ['computer', DESKTOP, 'click']]) {
    const p = await open(vp)
    const ops = await entries(p, 'operators')
    for (const i of [0, ops.findIndex((q) => q.includes('<'))]) {
      for (const typed of ['half a message', '/search old words']) {
        await help(p)
        await p.$eval(BOX, (el) => { el.focus(); el.select() }) // a kept draft goes
        await p.type(BOX, typed)
        await press(p, how, 'operators', i)
        const { s, pass } = await settle(p, wantOf(ops[i]))
        ok(`${where}: "${typed}" in the box is replaced by ${ops[i]}`, pass, pass ? undefined : s)
      }
    }
    await shot(p, `pattern-${where}`)
    await p.close()
  }

  /* 4 the phone's rows: >= 44 px, inside the screen, the same words in every language */
  {
    const p = await open(PHONE)
    const words = [...await entries(p, 'examples'), ...await entries(p, 'operators')].join('|')
    for (const [vp, locale] of [[PHONE, ''], [NARROW, ''], ...LOCALES.map((l) => [NARROW, l])]) {
      await setPageViewport(p, vp)
      await help(p, `${locale ? '/' + locale : ''}/search`)
      const m = await p.evaluate((sel) => {
        const rows = [...document.querySelectorAll(`${sel} li`)]
        const hits = rows.map((li) => li.querySelector('button')).filter(Boolean).map((b) => b.getBoundingClientRect())
        const scroll = document.querySelector('.side-search__scroll')
        return {
          rows: rows.length, buttons: hits.length, dir: document.documentElement.dir || 'ltr',
          low: hits.length ? Math.min(...hits.map((r) => r.height)) : 0,
          out: hits.filter((r) => r.left < 0 || r.right > innerWidth).length,
          x: scroll.scrollWidth - scroll.clientWidth,
          words: rows.map((li) => li.querySelector('code').textContent.replace(/^\/search: /, '')).join('|'),
        }
      }, HELP)
      const same = m.words === words
      delete m.words
      ok(`${vp.width} px ${locale || 'en'}: every row is a button >= 44 px inside the screen`, m.buttons === m.rows && m.low >= 44 && !m.out && m.x <= 0 && same, m)
      await shot(p, `help-${vp.width}-${locale || 'en'}`)
    }
    /* right to left: a tap runs it there too */
    await help(p, '/he/search')
    const q = (await entries(p, 'operators'))[0]
    await press(p, 'tap', 'operators', 0)
    const { s, pass } = await settle(p, ran(q))
    ok(`360 px he tap: ${q}`, pass, pass ? undefined : s)
    await p.close()
  }
  ok('no page errors', errors.length === 0, errors.length ? errors.slice(0, 3) : undefined)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `search-help-tap: ${failed} of ${results.length} FAILED` : `search-help-tap: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
