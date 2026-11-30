// SPL-6897 (owner HUM-10, t1 f49c3367): "while cycling trough alternative
// items - it MUST be 100% clear which is the selected one and wich one is the
// alternative colored one" and "the selected one should be 3D wise uppped".
//
// On a channel list whose cards alternate two shades, the selected card's
// painted fill stands apart from BOTH shades (a luminance step of at least
// MIN_STEP:1 from each), and it is the only card that carries the
// --elev-card-selected elevation. It follows the selection: a click on the
// next card, and ArrowDown then Enter from the keyboard; between the two
// keys the focused card's fill is at least MIN_STEP:1 from the selected
// one. Dark, light and the owner's light-violet; desktop and 390 px. One
// shot per theme (desktop) is written under a per-run temp directory.
//
//   pnpm run test:e2e selected-card-raised
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { retryOnNetworkChanged, watchPage } from './lib/page-log.mjs'
import { applyViewport, setPageViewport, CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/lobby'
const MIN_STEP = 1.3
const SHOT_DIR = mkdtempSync(join(tmpdir(), 'selected-card-raised-'))
const WIDTHS = [
  { name: 'desktop', width: 1440, height: 900 },
  { name: 'phone', width: 390, height: 844 },
]
const THEMES = ['dark', 'light', 'light-violet']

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
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/* The paint helpers, installed in every page before its scripts run:
   window.__paint.painted(el) composites an element's background over every
   ancestor's; window.__paint.step(a, b) is the WCAG luminance ratio. */
function installPaint() {
  const parse = (c) => {
    const m = String(c).match(/rgba?\(([^)]+)\)/)
    if (!m) return [0, 0, 0, 0]
    const p = m[1].split(/[ ,/]+/).filter(Boolean).map(Number)
    return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]
  }
  const painted = (el) => {
    const layers = []
    for (let n = el; n && n.nodeType === 1; n = n.parentElement) {
      const c = parse(getComputedStyle(n).backgroundColor)
      if (c[3] > 0) layers.push(c)
      if (c[3] >= 1) break
    }
    let out = [255, 255, 255]
    for (const c of layers.reverse()) out = out.map((v, i) => v * (1 - c[3]) + c[i] * c[3])
    return out.map(Math.round)
  }
  const lum = (rgb) => {
    const [r, g, b] = rgb.map((v) => v / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const step = (a, b) => {
    const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x)
    return (hi + 0.05) / (lo + 0.05)
  }
  window.__paint = { painted, step }
}

/* What the page paints under each card of the selected card's list: its own
   background composited over every ancestor's, the luminance step from the
   selected card to each zebra shade, and which cards carry the elevation. */
function readList(page) {
  return page.evaluate(() => {
    const { painted, step } = window.__paint
    const selected = document.querySelector('article.msg.selected')
    if (!selected || !selected.parentElement) return null
    const cards = [...selected.parentElement.querySelectorAll(':scope > article.msg, :scope > * > article.msg')]
    const probe = document.createElement('div')
    probe.style.boxShadow = 'var(--elev-card-selected)'
    document.body.appendChild(probe)
    const elev = getComputedStyle(probe).boxShadow
    probe.remove()
    const at = (el) => cards.indexOf(el)
    const sel = painted(selected)
    /* The shade of the selected card's own slot: the same card read once
       with the class off (synchronous, so nothing re-renders in between),
       focus moved off it first so the focus fill does not count. The other
       shade: any card of the other parity. With three cards and the middle
       one selected, both others share one parity, so this is what gives the
       second shade. */
    if (document.activeElement && document.activeElement.blur) document.activeElement.blur()
    selected.classList.remove('selected')
    const own = painted(selected)
    selected.classList.add('selected')
    const other = cards.find((c) => c !== selected && at(c) % 2 !== at(selected) % 2)
    const mine = at(selected) % 2 === 0 ? 'odd' : 'even'
    const shades = mine === 'odd'
      ? { odd: own, even: other ? painted(other) : null }
      : { odd: other ? painted(other) : null, even: own }
    return {
      n: cards.length,
      id: selected.getAttribute('data-msg-id'),
      index: at(selected),
      sel,
      shades,
      steps: {
        odd: shades.odd ? Number(step(sel, shades.odd).toFixed(3)) : null,
        even: shades.even ? Number(step(sel, shades.even).toFixed(3)) : null,
      },
      zebraDiffer: Boolean(shades.odd && shades.even && shades.odd.join() !== shades.even.join()),
      elev,
      raised: cards.filter((c) => getComputedStyle(c).boxShadow === elev).map(at),
      ids: cards.map((c) => c.getAttribute('data-msg-id')),
      box: (() => {
        const r = selected.parentElement.getBoundingClientRect()
        return { x: r.x, y: r.y, width: r.width, height: r.height }
      })(),
    }
  })
}

/* Mid-walk, after ArrowDown and before Enter: the keyboard focus sits on
   a card that is NOT the selected one. Its focus fill (--color-selected)
   must stand apart from the selected card's fill, or while cycling the two
   read the same (R7 W1, owner ask 1). */
function readFocus(page) {
  return page.evaluate(() => {
    const { painted, step } = window.__paint
    const focused = document.activeElement
    const selected = document.querySelector('article.msg.selected')
    if (!focused || !selected || !focused.matches('article.msg')) return { focusOnCard: false }
    const sel = painted(selected)
    const foc = painted(focused)
    return {
      focusOnCard: true,
      other: focused !== selected,
      visible: focused.matches(':focus-visible'),
      sel,
      foc,
      step: Number(step(sel, foc).toFixed(3)),
    }
  })
}

function judge(tag, how, s) {
  ok(`${tag} ${how}: the list alternates two shades`, Boolean(s && s.n >= 3 && s.zebraDiffer), s && { n: s.n, shades: s.shades })
  ok(`${tag} ${how}: the selected fill is >= ${MIN_STEP}:1 from both zebra shades`,
    Boolean(s && s.steps.odd >= MIN_STEP && s.steps.even >= MIN_STEP), s && { sel: s.sel, steps: s.steps })
  ok(`${tag} ${how}: the selected card alone carries the elevation`,
    Boolean(s && s.elev && s.elev !== 'none' && s.raised.length === 1 && s.raised[0] === s.index), s && { elev: s.elev, raised: s.raised, index: s.index })
}

async function openOnce(page, theme) {
  /* nuxi dev reloads once while it warms up and destroys the context. */
  for (let i = 0; ; i++) {
    try {
      await page.goto(server.base + PATH, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      await page.evaluate((t) => {
        document.documentElement.setAttribute('data-theme', t)
        try { localStorage.setItem('spool-theme', t) } catch { /* private mode */ }
      }, theme)
      await page.waitForSelector('article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
      await sleep(200)
      await page.$eval('article.msg[data-msg-id]', (el) => el.click())
      await page.waitForSelector('article.msg.selected', { timeout: NAV_TIMEOUT })
      await sleep(200)
      return
    } catch (e) {
      if (i >= 2 || !/context was destroyed|detached|navigation/i.test(String(e))) throw e
    }
  }
}

/* On a phone the open topic hides the list (display:none); show it again so
   the cards can be read, focused and clicked. The cards' rules are unchanged. */
async function showList(page, vp) {
  if (vp.name !== 'phone') return
  await page.addStyleTag({ content: '.spool-shell > .spool-main { display: flex !important; }' })
  await sleep(300)
}

const settle = async (page) => {
  await page.mouse.move(1, 1)
  await sleep(250)
}

const server = await startServer()
const browser = await launch()
try {
  for (const theme of THEMES) {
    for (const vp of WIDTHS) {
      const tag = `${theme} ${vp.name}`
      const page = watchPage(await browser.newPage(), tag)
      await setPageViewport(page, vp)
      await page.evaluateOnNewDocument((t) => {
        try { localStorage.setItem('spool-theme', t) } catch { /* private mode */ }
      }, theme)
      await page.evaluateOnNewDocument(installPaint)
      await retryOnNetworkChanged(PATH, () => openOnce(page, theme))
      await applyViewport(page, vp)
      await showList(page, vp)
      await settle(page)
      const first = await readList(page)
      judge(tag, 'first card', first)

      if (vp.name === 'desktop' && first && first.box.width > 0) {
        const b = first.box
        const clip = { x: Math.max(0, b.x), y: Math.max(0, b.y), width: Math.min(b.width, vp.width - b.x), height: Math.min(Math.max(b.height, 1), 640) }
        const shot = join(SHOT_DIR, `${theme}-desktop.png`)
        await page.screenshot({ path: shot, clip })
        console.log(`  SHOT ${shot}`)
      }

      /* a click on the next card moves the selection, fill and raise with it */
      const nextId = first && first.ids[first.index + 1]
      if (nextId) {
        await page.$eval(`article.msg[data-msg-id="${nextId}"]`, (el) => el.click())
        await sleep(300)
        await showList(page, vp)
        await settle(page)
      }
      const clicked = await readList(page)
      ok(`${tag} click: the selection moved to the next card`, Boolean(nextId && clicked && clicked.id === nextId), clicked && { want: nextId, got: clicked.id })
      judge(tag, 'click', clicked)

      /* the keyboard: ArrowDown walks the focus, Enter opens that card */
      const keyId = clicked && clicked.ids[clicked.index + 1]
      if (keyId) {
        await page.$eval('article.msg.selected', (el) => el.focus({ focusVisible: true }))
        await page.keyboard.press('ArrowDown')
        await sleep(150)
        const f = await readFocus(page)
        ok(`${tag} keyboard: the focused card is not the selected one`, Boolean(f.focusOnCard && f.other && f.visible), f)
        ok(`${tag} keyboard: the focus fill is >= ${MIN_STEP}:1 from the selected fill`, Boolean(f.step >= MIN_STEP), f)
        await page.keyboard.press('Enter')
        await sleep(300)
        await showList(page, vp)
        await settle(page)
      }
      const keyed = await readList(page)
      ok(`${tag} keyboard: ArrowDown + Enter moved the selection`, Boolean(keyId && keyed && keyed.id === keyId), keyed && { want: keyId, got: keyed.id })
      judge(tag, 'keyboard', keyed)
      await page.close()
    }
  }
} finally {
  await browser.close().catch(() => {})
  await server.stop()
}

console.log(`SHOT_DIR=${SHOT_DIR}`)
const failed = results.filter((r) => !r.ok)
if (failed.length) {
  console.error(`FAIL ${failed.length} selected-card-raised assertion(s)`)
  process.exit(1)
}
console.log(`PASS selected-card-raised ${results.length}`)
