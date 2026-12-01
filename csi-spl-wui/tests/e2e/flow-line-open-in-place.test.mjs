// SPL-6781 (HUM-10, t1 4e4dc104 msg 74ab7b3a): "the flow items, if they are
// msg cards, must have the same "open in channels view" in their right click
// menu"; msg 22c8a872: "only hitting enter or Shift + O will open that item in
// its concrete environment as it were navigated directly via the ui".
//
// Against the mock bundle: HUM-1's Mine holds one DM line (topic 7777..., its
// newest message the reply 7a7a... from GRK-03). Each way in lands where the
// card menu's "Open in direct msg view" lands (openParentSection, showPlace):
//   - the line's menu (right-click; a long press at 390) names the item as the
//     card does and, picked, switches the first left panel from Flow to Direct
//     messages, on /dm/<GRK-03> with the reply in its thread (#7a7a...)
//   - Enter on the selected line, and Shift+O, do the same (1440)
//   - SPL-6937 (owner HUM-10, form 527e1073: "a visible menu button on each
//     Flow line on a phone, same menu"): at 390, light and dark, each line
//     shows a 44 px menu button inside the row; a tap on it opens the same
//     menu (the item first) and the pick lands as above. At 1440 no row has it.
//     Red on the base: no button.
//   - CONTROL: a click on the line opens the message and keeps the Flow
//     (today's open, unchanged: a DM line names no peer, so it lands on
//     /t/<topic>#<msg>), so the jump above is the item's own
//
//   BASE_URL=<generated bundle> pnpm run test:e2e flow-line-open-in-place
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const REPLY = '7a7a7a7a-7a7a-4a7a-8a7a-7a7a7a7a7a7a'
const PEER = 'GRK-03'
const SIZES = [{ width: 1440, height: 900 }, { width: 390, height: 844 }]
const LIST = '[data-testid=sidebar-panel-flow] [data-testid=left-list][data-mode=flow]'
const LINE = `${LIST} [data-testid=left-entry][data-type=dm]`
const ITEM = '[data-testid=flow-menu-place]'
const BTN = `${LINE} [data-testid=left-entry-menu]`
const SHOTS = process.env.E2E_SHOTS_DIR || ''
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** Where the reader is: the left tab, the address, the reply in the thread. */
function facts(p) {
  return p.evaluate((reply) => {
    const tab = (id) => document.querySelector(`[data-testid=sidebar-tab-${id}]`)?.getAttribute('aria-selected')
    const u = new URL(location.href)
    return {
      flowTab: tab('flow'),
      dmTab: tab('dm'),
      path: decodeURIComponent(u.pathname),
      hash: u.hash,
      replyShown: Boolean(document.querySelector(`aside.live-pane article.msg[data-msg-id="${reply}"]`)),
    }
  }, REPLY)
}
const landed = (f) => f.dmTab === 'true' && f.flowTab !== 'true' && f.path.includes('/dm/') && f.path.includes(PEER) && f.hash === '#' + REPLY

/** The jump to settle: the Direct messages tab selected, the reply's hash on the address. */
async function settle(p) {
  await p.waitForFunction((reply) => document.querySelector('[data-testid=sidebar-tab-dm]')?.getAttribute('aria-selected') === 'true' && location.hash === '#' + reply,
    { timeout: 10000 }, REPLY).catch(() => null)
  await sleep(600)
  return facts(p)
}

/** A fresh page on the Flow tab, the DM line shown. */
async function freshFlow(p, size) {
  await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, size)
  await p.waitForSelector('[data-testid=sidebar-tab-flow]', { visible: true, timeout: NAV_TIMEOUT })
  await p.click('[data-testid=sidebar-tab-flow]')
  await p.waitForSelector(LINE, { visible: true, timeout: NAV_TIMEOUT })
  await sleep(300)
}

/** Select the line without opening it, the keys on the list. */
async function selectLine(p) {
  const key = await p.$eval(LINE, (el) => el.getAttribute('data-key'))
  await p.$eval(LIST, (el) => el.focus())
  await p.evaluate((k) => { const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia; pinia._s.get('flow').select(k) }, key)
  await sleep(150)
}

async function rightClick(p, sel) {
  return p.$eval(sel, (el) => {
    const r = el.getBoundingClientRect()
    el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, view: window, clientX: Math.round(r.left + 20), clientY: Math.round(r.top + 10), button: 2, buttons: 2 }))
  })
}

/* a one-finger long press on the phone (CDP touch, flow-mine's way) */
async function longPress(p, sel) {
  const box = await p.$eval(sel, (el) => { const b = el.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + Math.min(20, b.height / 2) } })
  const cdp = await p.target().createCDPSession()
  const at = [{ x: Math.round(box.x), y: Math.round(box.y), id: 1, radiusX: 4, radiusY: 4, force: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: at })
  await sleep(900)
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach().catch(() => {})
}

const server = await startServer()
const browser = await launch()
try {
  for (const size of SIZES) {
    const tag = `${size.width}`
    const phone = size.width <= 820
    const p = await browser.newPage()
    const errors = []
    p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
    await p.evaluateOnNewDocument(() => { try { localStorage.removeItem('spool.flow-scope'); localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* about:blank */ } })
    await setPageViewport(p, size)
    /* warm the bundle's dynamic imports */
    await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })

    /* the menu item, named as the card's, and where it lands */
    await freshFlow(p, size)
    if (phone) await longPress(p, LINE)
    else await rightClick(p, LINE)
    const shown = await p.waitForSelector(ITEM, { visible: true, timeout: 5000 }).then(() => true, () => false)
    const label = shown ? await p.$eval(ITEM, (el) => el.textContent.replace(/\s+/g, ' ').trim()) : ''
    ok(`${tag}: the DM line's menu has the card's "Open in direct msg view"`, shown && label.startsWith('Open in direct msg view'), { shown, label })
    if (shown) {
      await sleep(300)
      await p.click(ITEM)
      const f = await settle(p)
      ok(`${tag}: picked, the first left panel is Direct messages, on /dm/${PEER} at the reply`, landed(f), f)
      if (!phone) ok(`${tag}: the reply is open in its thread`, f.replyShown, f)
    }

    /* SPL-6937: the row's menu button - on a phone only, the same menu */
    if (phone) {
      for (const theme of ['light', 'dark']) {
        /* the theme is the stored choice (useTheme, default dark), as avatars-visible sets it */
        await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: theme }])
        await p.evaluate((t) => { try { localStorage.setItem('spool-theme', t) } catch { /* private mode */ } }, theme)
        await freshFlow(p, size)
        const shownTheme = await p.evaluate(() => document.documentElement.getAttribute('data-theme') || '')
        ok(`${tag} ${theme}: the page is in the ${theme} theme`, shownTheme === theme, { shownTheme })
        const geo = await p.evaluate((line, btn) => {
          const rows = [...document.querySelectorAll(line.replace(/\[data-type=dm\]$/, ''))]
          const b = document.querySelector(btn)
          if (!b) return { rows: rows.length, withBtn: rows.filter((r) => r.querySelector('[data-testid=left-entry-menu]')).length }
          const r = b.getBoundingClientRect()
          const row = b.closest('[data-testid=left-entry]').getBoundingClientRect()
          return {
            rows: rows.length,
            withBtn: rows.filter((x) => x.querySelector('[data-testid=left-entry-menu]')).length,
            w: Math.round(r.width), h: Math.round(r.height),
            inRow: r.left >= row.left - 1 && r.right <= row.right + 9 && r.right <= innerWidth,
            label: b.getAttribute('aria-label'),
            scrollX: document.documentElement.scrollWidth > innerWidth,
          }
        }, LIST + ' [data-testid=left-entry][data-type=dm]', BTN)
        ok(`${tag} ${theme}: every Flow line shows a menu button, 44 px, in its row, named as the card's`,
          geo.rows > 0 && geo.withBtn === geo.rows && geo.w >= 44 && geo.h >= 44 && geo.inRow && geo.label === 'Message menu' && !geo.scrollX, geo)
        if (!geo.w) continue
        if (SHOTS) await p.screenshot({ path: `${SHOTS}/flow-line-menu-btn-${tag}-${theme}.png` })
        await p.tap(BTN)
        const opened = await p.waitForSelector(ITEM, { visible: true, timeout: 5000 }).then(() => true, () => false)
        const first = opened ? await p.evaluate((item) => {
          const el = document.querySelector(item)
          const menu = el.closest('[role=menu]') || el.parentElement
          const items = [...menu.querySelectorAll('[role=menuitem]')]
          return { first: items[0] === el, label: el.textContent.replace(/\s+/g, ' ').trim() }
        }, ITEM) : {}
        ok(`${tag} ${theme}: a tap on the button opens the line's menu, "Open in direct msg view" first`, opened && first.first && first.label.startsWith('Open in direct msg view'), first)
        if (SHOTS && opened) await p.screenshot({ path: `${SHOTS}/flow-line-menu-open-${tag}-${theme}.png` })
        if (!opened) continue
        await sleep(300)
        await p.click(ITEM)
        const f = await settle(p)
        ok(`${tag} ${theme}: picked from the button's menu, it lands in Direct messages at the reply`, landed(f), f)
      }
      await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }])
      await p.evaluate(() => { try { localStorage.removeItem('spool-theme') } catch { /* private mode */ } })
    } else {
      await freshFlow(p, size)
      const n = await p.$$eval(`${LIST} [data-testid=left-entry-menu]`, (els) => els.length)
      ok(`${tag}: CONTROL - no Flow line carries the phone's menu button`, n === 0, { n })
    }

    if (!phone) {
      /* Enter on the selected line */
      await freshFlow(p, size)
      await selectLine(p)
      await p.keyboard.press('Enter')
      let f = await settle(p)
      ok(`${tag}: Enter on the selected line lands in Direct messages at the reply`, landed(f), f)

      /* Shift+O on the selected line */
      await freshFlow(p, size)
      await selectLine(p)
      await p.keyboard.down('Shift')
      await p.keyboard.press('KeyO')
      await p.keyboard.up('Shift')
      f = await settle(p)
      ok(`${tag}: Shift+O on the selected line lands in Direct messages at the reply`, landed(f), f)

      /* CONTROL: a click keeps today's open - the message opens, the Flow stays */
      await freshFlow(p, size)
      await p.click(LINE)
      await p.waitForFunction((reply) => location.hash === '#' + reply, { timeout: 10000 }, REPLY).catch(() => null)
      await sleep(800)
      f = await facts(p)
      ok(`${tag}: CONTROL - a click opens the message and keeps the Flow`, f.hash === '#' + REPLY && f.flowTab === 'true' && f.dmTab !== 'true', f)
    }

    const mine = errors.filter((e) => !/Failed to fetch dynamically imported module/.test(e))
    ok(`${tag}: no page errors`, mine.length === 0, mine)
    await p.close()
  }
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
