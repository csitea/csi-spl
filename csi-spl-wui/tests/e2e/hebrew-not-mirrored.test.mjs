// SPL-10237: a Hebrew page was drawn mirrored. Scoped rules written as
// `:global([dir="rtl"]) .y` lose `.y` in the build and hit <html>
// (tests/unit/scoped-global.test.mjs finds that form in the source). Here, on
// the generated bundle, in Hebrew and in English, at 1440 and 390 px:
//   - <html> has no transform and no mask, on every page opened;
//   - each arrow, the phone's dock button, the dock's hint fade and the two card
//     swipes these rules were written for turn in Hebrew, and only there.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e hebrew-not-mirrored
//   SHOT_DIR=<dir> also writes <lang>-<width>-<page>.png
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const TURNED = 'matrix(-1, 0, 0, 1, 0, 0)'

const results = []
function check(name, pass, ev) {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const mod = await import(pathToFileURL(createRequire(import.meta.url).resolve('puppeteer-core')).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/** The computed `prop` of the first drawn `sel`, or null when none comes. */
async function styleOf(p, sel, prop) {
  const seen = await p.waitForFunction((s) => [...document.querySelectorAll(s)].some((e) => e.getClientRects().length), { timeout: STEP }, sel).catch(() => null)
  return seen && p.evaluate((s, k) => getComputedStyle([...document.querySelectorAll(s)].find((e) => e.getClientRects().length))[k], sel, prop)
}

/** Opens `path` in `lang`; every page opened proves its own <html>. */
async function open(browser, base, { lang, width }, path) {
  const p = await browser.newPage()
  const vp = { width, height: width < 600 ? 844 : 900 }
  await setPageViewport(p, vp)
  await p.evaluateOnNewDocument((c) => { try { localStorage.setItem('spool.mock.session', JSON.stringify(c)); localStorage.setItem('spool.mock.issues-shaped', '1') } catch { /* about:blank */ } }, CLAIMS)
  await p.goto(`${base}${lang === 'en' ? '' : '/' + lang}${path}`, { waitUntil: 'networkidle2', timeout: NAV })
  await applyViewport(p, vp)
  return p
}

async function html(p, at, lang) {
  const h = await p.evaluate(() => {
    const s = getComputedStyle(document.documentElement)
    return { dir: s.direction, transform: s.transform, mask: s.maskImage }
  })
  check(`${at}: the page is ${lang === 'he' ? 'right to left' : 'left to right'}, <html> not turned, moved or masked`,
    h.dir === (lang === 'he' ? 'rtl' : 'ltr') && h.transform === 'none' && h.mask === 'none', h)
}

async function shot(p, name) {
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/${name}.png` })
}

async function arrow(p, at, what, sel, lang) {
  const got = await styleOf(p, sel, 'transform')
  check(`${at}: ${what} ${lang === 'he' ? 'is turned' : 'is not turned'}`, got === (lang === 'he' ? TURNED : 'none'), got)
}

/** One finger 50 px towards the line's end (the card's menu, short of the
    threshold), from the end half: the start half is the phone's Back. Read
    while it is down: the card follows the finger, <html> stays. */
async function swipe(p, at, sel, lang) {
  const dx = lang === 'he' ? -50 : 50
  await p.waitForSelector(sel, { visible: true, timeout: STEP }).catch(() => null)
  const b = await p.evaluate((s, d) => {
    const e = [...document.querySelectorAll(s)].find((x) => x.getClientRects().length)
    if (!e) return null
    e.scrollIntoView({ block: 'center' })
    const r = e.getBoundingClientRect()
    return { x: window.innerWidth / 2 + d, y: r.top + Math.min(r.height / 2, 30) }
  }, sel, dx / 2)
  if (!b) return check(`${at}: a card to swipe`, false, sel)
  const cdp = await p.createCDPSession()
  const touch = (type, x) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: x === null ? [] : [{ x: Math.round(x), y: Math.round(b.y), id: 1 }] })
  await touch('touchStart', b.x)
  for (let i = 1; i <= 10; i++) {
    await touch('touchMove', b.x + (dx * i) / 10)
    await sleep(16)
  }
  const got = await p.evaluate((s) => {
    const e = [...document.querySelectorAll(s)].find((x) => x.getClientRects().length)
    return { card: new DOMMatrix(getComputedStyle(e).transform).e, page: getComputedStyle(document.documentElement).transform }
  }, sel)
  await touch('touchEnd', null)
  await cdp.detach()
  check(`${at}: the card moves with the finger, the page does not`, Math.sign(got.card) === Math.sign(dx) && Math.abs(got.card) > 20 && got.page === 'none', got)
}

async function desktop(browser, base, lang) {
  const o = { lang, width: 1440 }
  let at = `${lang} 1440 /docs`
  let p = await open(browser, base, o, '/docs/README.md')
  await arrow(p, at, 'a closed folder\'s arrow', '[data-test=docs-dir] [data-icon=chevron-right]', lang)
  await arrow(p, at, 'a closed workspace folder\'s arrow', '.ws-tree [data-test=ws-docs-dir] [data-icon=chevron-right]', lang)
  await html(p, at, lang)
  await shot(p, `${lang}-1440-docs`)
  await p.close()

  at = `${lang} 1440 /workspace/docs`
  p = await open(browser, base, o, '/workspace/docs')
  await arrow(p, at, 'a closed row\'s arrow', '[data-test=file-tree-toggle] [data-icon=chevron-right]', lang)
  await html(p, at, lang)
  await shot(p, `${lang}-1440-workspace-docs`)
  await p.close()
}

async function phone(browser, base, lang) {
  const o = { lang, width: 390 }
  let at = `${lang} 390 /channel`
  let p = await open(browser, base, o, '/channel/alerts')
  await arrow(p, at, 'the header\'s back arrow', '.mobile-back__glyph', lang)
  await arrow(p, at, 'the dock\'s back arrow', '.dock-back__glyph', lang)
  const fade = await styleOf(p, '.composer--dock textarea:placeholder-shown', 'maskImage')
  check(`${at}: the dock's hint fades at its end`, fade?.startsWith(`linear-gradient(${lang === 'he' ? 270 : 90}deg`), fade)
  await html(p, at, lang)
  await shot(p, `${lang}-390-channel`)
  await swipe(p, at, 'article.msg.msg--swipe', lang)
  await p.close()

  at = `${lang} 390 /issues`
  p = await open(browser, base, o, '/issues')
  await html(p, at, lang)
  await shot(p, `${lang}-390-issues`)
  await swipe(p, at, '[data-test=issues-card]', lang)
  await p.close()

  at = `${lang} 390 /monitoring/lanes`
  p = await open(browser, base, o, '/monitoring/lanes')
  await styleOf(p, '.phone-dock-btn', 'transform')
  const mid = await p.evaluate(() => {
    const r = document.querySelector('.phone-dock-btn')?.getBoundingClientRect()
    return r ? Math.round(r.left + r.width / 2) : null
  })
  check(`${at}: the button above the dock is centred`, mid !== null && Math.abs(mid - 195) <= 1, mid)
  await html(p, at, lang)
  await shot(p, `${lang}-390-lanes`)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const lang of ['he', 'en']) {
    await desktop(browser, server.base, lang)
    await phone(browser, server.base, lang)
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(`${results.length - failed}/${results.length} checks passed`)
process.exit(failed ? 1 : 0)
