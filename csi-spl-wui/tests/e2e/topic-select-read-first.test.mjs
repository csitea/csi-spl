// SPL-9743 (owner HUM-10, t1 894d83a8, msg 089cac8a: "First in the bar when
// discussions are ticked, always visible without a swipe"): the selection
// bar's Mark as read on a phone, in a REAL browser against the mock bundle,
// at 390x844 and 360x640 touch, each in its own browser context. On a
// channel page, in #issues and on Monitoring -> Topics, topics ticked:
//   F  Mark as read is the first action
//   V  with the actions strip at its start AND swiped to its end, the button
//      lies wholly on screen, 44 x 44, and is what a tap at its centre hits;
//      at the end the strip has really moved and the last action is whole
//   R  the bar is one 44 px row: page box, count and Clear on screen, nothing
//      wider than the screen
//   D  the same right to left (channel page): the button at the strip's right
//   T  a tap on it, the strip at its end, marks the ticked topics as read
// and at 1280 px (channel page) F alone.
//
// CONTROL: on origin/master Multicast is first and Mark as read scrolls with
// the strip, so F, V and D fail.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-select-read-first
//   OUT=<dir> THEME=dark|light   also writes a screenshot per page
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const THEME = process.env.THEME || 'dark'
if (OUT) mkdirSync(OUT, { recursive: true })
const PHONES = [{ width: 390, height: 844 }, { width: 360, height: 640 }]
const BAR = '[data-test=topic-select-bar]'
const READ = `${BAR} [data-test=topic-select-act-read]`

/* #alerts: 12 more discussions, so the count has two digits */
const LINES = Array.from({ length: 12 }, (_, i) => {
  const id = `974300${String(i).padStart(2, '0')}-9743-4974-8974-974397439743`
  return { v: 1, msg_id: id, task_id: id, ts: `2026-09-18T11:${String(i).padStart(2, '0')}:00Z`, from: 'CLE-07', from_box: 'box-a', to: '@channel', to_box: 'box-wui', kind: 'note', body: `read first topic ${i + 1}`, channel: 'alerts', parent_task_id: null, files: [], is_parent: 1 }
})

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** true once fn(arg) holds in the page, false when it never does */
const until = (p, fn, arg, timeout = 8000) => p.waitForFunction(fn, { timeout }, arg).then(() => true, () => false)
const push = (p, path) => p.evaluate((to) => { document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to) }, path)

/** The strip swiped to its start or its end, then the bar as it is drawn. */
const measure = (p, end) => p.evaluate(({ BAR, end }) => {
  const b = document.querySelector(BAR)
  const strip = b.querySelector('.topic-select__acts')
  const rtl = getComputedStyle(b).direction === 'rtl'
  strip.scrollLeft = end ? (rtl ? -9999 : 9999) : 0
  const rect = (e) => { const r = e.getBoundingClientRect(); return { l: r.left, r: r.right, w: r.width, h: r.height, t: r.top } }
  const whole = (e) => {
    const r = e.getBoundingClientRect()
    const at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
    return r.width > 0 && r.left >= -0.5 && r.right <= innerWidth + 0.5 && e.contains(at)
  }
  const acts = [...b.querySelectorAll('[data-test^=topic-select-act-]')]
  const read = b.querySelector('[data-test=topic-select-act-read]')
  const s = strip.getBoundingClientRect()
  const last = acts[acts.length - 1].getBoundingClientRect()
  return {
    ids: acts.map((e) => e.getAttribute('data-test').replace('topic-select-act-', '')),
    read: rect(read),
    readWhole: whole(read),
    /* its own edges too: a neighbour or the strip's clip never covers a part of it */
    edges: [2, read.offsetWidth - 2].every((dx) => { const r = read.getBoundingClientRect(); return read.contains(document.elementFromPoint(r.left + dx, r.top + r.height / 2)) }),
    lastWhole: last.left >= s.left - 1 && last.right <= s.right + 1,
    scrolled: Math.abs(strip.scrollLeft),
    strip: { l: s.left, r: s.right },
    row: rect(b),
    box: whole(b.querySelector('[data-test=topic-select-page]')),
    count: b.querySelector('[data-test=topic-select-count]').getBoundingClientRect().width,
    clear: whole(b.querySelector('[data-test=topic-select-clear]')),
    over: { bar: b.scrollWidth - b.clientWidth, page: document.documentElement.scrollWidth - innerWidth },
  }
}, { BAR, end })

const onScreen = (m) => m.readWhole && m.edges && m.read.w >= 43.5 && m.read.h >= 43.5
const oneRow = (m) => Math.abs(m.row.h - 44) <= 1 && m.box && m.count > 0 && m.clear && m.over.bar <= 0 && m.over.page <= 0

async function checkBar(p, tag) {
  const a = await measure(p, false)
  ok(`${tag} F Mark as read is the first action`, a.ids[0] === 'read', a.ids)
  ok(`${tag} V at the strip's start it is whole and a tap hits it`, onScreen(a), a)
  ok(`${tag} R one 44 px row: page box, count, Clear, no overflow`, oneRow(a), a)
  if (OUT) await p.screenshot({ path: `${OUT}/${tag.replace(/\W+/g, '-')}-${THEME}.png` })
  const z = await measure(p, true)
  ok(`${tag} V the strip moves to its end, its last action whole`, z.scrolled > 0 && z.lastWhole, z)
  ok(`${tag} V at the strip's end it is whole and a tap hits it`, onScreen(z), z)
  ok(`${tag} R at the strip's end the row is the same`, oneRow(z), z)
  if (OUT) await p.screenshot({ path: `${OUT}/${tag.replace(/\W+/g, '-')}-end-${THEME}.png` })
}

/** The channel's topics, all ticked by the header's tick: `min` at least. */
async function tickListed(p, min) {
  await p.waitForSelector('[data-test=topic-select-listed]', { visible: true, timeout: NAV_TIMEOUT })
  await p.click('[data-test=topic-select-listed]')
  return until(p, ([b, n]) => Number(document.querySelector(b)?.getAttribute('data-count')) >= n, [BAR, min])
}
async function clear(p) {
  await p.click('[data-test=topic-select-clear]')
  return until(p, (b) => !document.querySelector(b), BAR)
}

async function phone(p, base, size) {
  const w = size.width
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, size)
  ok(`${w} channel: discussions are ticked`, await tickListed(p, 10))
  await checkBar(p, `${w} channel`)

  await p.evaluate(() => { document.documentElement.dir = 'rtl' })
  await checkBar(p, `${w} rtl`)
  const d = await measure(p, true)
  ok(`${w} rtl D it sits at the strip's right edge`, Math.abs(d.read.r - d.strip.r) <= 1, d)
  await p.evaluate(() => { document.documentElement.dir = 'ltr' })

  /* the selection goes along to another page of the workspace */
  await push(p, '/monitoring/topics')
  ok(`${w} topics page: the bar is there`, await until(p, (b) => location.pathname.endsWith('/monitoring/topics') && document.querySelector('[data-test=topics-page]')?.querySelector(b), BAR))
  await checkBar(p, `${w} topics page`)
  await clear(p)

  await push(p, '/channel/issues')
  await until(p, () => location.pathname.endsWith('/channel/issues'))
  ok(`${w} issues: issue discussions are ticked`, await tickListed(p, 1))
  await checkBar(p, `${w} issues`)

  const at = (await measure(p, true)).read
  await p.touchscreen.tap(at.l + at.w / 2, at.t + at.h / 2)
  ok(`${w} T a tap on it, the strip at its end, runs Mark as read`, await until(p, () => /^Marked as read: /.test(document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent.trim() || '')))
}

async function desktop(p, base, size) {
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, size)
  ok('1280 channel: discussions are ticked', await tickListed(p, 10))
  const m = await measure(p, false)
  ok('1280 F Mark as read is the first action, then Multicast', m.ids[0] === 'read' && m.ids[1] === 'multicast', m.ids)
  ok('1280 V a click at its centre hits it', await p.$eval(READ, (e) => { const r = e.getBoundingClientRect(); return e.contains(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)) }))
}

const server = await startServer()
const browser = await launch()
try {
  for (const size of [...PHONES, { width: 1280, height: 800 }]) {
    const ctx = await browser.createBrowserContext()
    const p = await ctx.newPage()
    const errors = []
    p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
    await p.evaluateOnNewDocument((theme, lines) => {
      try {
        localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 'mock' }))
        localStorage.setItem('spool-theme', theme)
        localStorage.setItem('spool.mock.extra-messages', JSON.stringify(lines))
        /* Monitoring -> Topics has rows (monitoring-topics-like-lanes) */
        localStorage.setItem('spool.mock.operator_admin', '1')
        localStorage.setItem('spool.mock.fleet_lanes', 'topics')
      } catch { /* about:blank */ }
    }, THEME, LINES)
    await setPageViewport(p, size)
    await (size.width < 768 ? phone : desktop)(p, server.base, size)
    ok(`${size.width} no page errors`, errors.length === 0, errors)
    await ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-select-read-first: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
