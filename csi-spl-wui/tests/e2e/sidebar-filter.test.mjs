// SPL-10439: the filter field over the Channels and the Direct messages list,
// at 1440 px and 390 px: typed letters keep the rows that hold them (case,
// accents), in order, and the rail's number stays; no match says so; Escape
// empties it; Enter opens the first row left; a phone: the bars a swipe took
// away come back when a typed letter shortens the list.
//   BASE_URL=<generated mock bundle> node tests/e2e/sidebar-filter.test.mjs
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

let bad = 0
const same = (name, got, want) => {
  const ok = JSON.stringify(got) === JSON.stringify(want) || !++bad
  console.log(`  ${ok ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(got)}${ok ? '' : ' want ' + JSON.stringify(want)}`)
}
/** 11 channels in the list, or 30 more agents */
const seed = (p, list) => p.evaluate((list) => {
  const ch = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel')
  if (list === 'dm') ch.dmAt = Object.fromEntries(Array.from({ length: 30 }, (_, i) => [`QWN-${40 + i}@box-q`, '2026-09-18T10:00:00Z']))
  else ch.channels = Array.from({ length: 11 }, (_, i) => ({ channel_id: 'x' + i, name: ['Café-plan', 'cafe-ops'][i] || 'room-' + i, created_by: 'HUM-1' }))
}, list)
async function swipeUp(p) {
  const cdp = await p.createCDPSession()
  const touch = (type, ...y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: y.map((y) => ({ x: 180, y, id: 1 })) })
  await touch('touchStart', 600)
  for (let y = 550; y >= 300; y -= 50) await touch('touchMove', y)
  await touch('touchEnd')
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const width of [1440, 390]) {
    for (const [list, text, held, open] of [['channels', 'FE', ['x0', 'x1'], '/channel/'], ['dm', 'n-41', ['QWN-41@box-q'], '/dm/']]) {
      const [at, phone] = [`${width} ${list}:`, width < 821]
      const p = await browser.newPage()
      await p.setViewport({ width, height: 900, isMobile: phone, hasTouch: phone })
      await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: 90000 })
      await p.click(`[data-testid=sidebar-tab-${list}]`)
      const FIELD = `#sidebar-panel-${list} [data-testid=sidebar-filter]`
      await seed(p, list)
      const field = await p.waitForSelector(FIELD, { visible: true, timeout: 15000 }).catch(() => null)
      same(`${at} a long list has the field`, Boolean(field), true)
      if (!field) continue
      const rows = () => p.$$eval(`#sidebar-panel-${list} .nav-row a.nav-item[data-key]`, (els) => els.filter((el) => el.getClientRects().length).map((el) => el.dataset.key))
      const rail = () => p.$eval(`[data-testid=sidebar-tab-${list}]`, (el) => el.innerText.trim())
      const [all, sum] = [await rows(), await rail()]
      if (list === 'dm') same(`${at} the rail counts an unread row (one the text hides)`, /1$/.test(sum), true)
      await field.type(text)
      same(`${at} "${text}" keeps its rows, and the rail's number`, [await rows(), await rail()], [held, sum])
      await field.type('zzz')
      same(`${at} no match`, [await rows(), await p.$eval(FIELD + ' + p', (el) => el.textContent)], [[], 'Nothing matches.'])
      await p.keyboard.press('Escape')
      same(`${at} Escape empties it`, [await field.evaluate((el) => el.value), await rows()], ['', all])
      same(`${at} 44 px on a phone, no sideways scroll`, await field.evaluate((el, phone) => [!phone || el.offsetHeight >= 44, document.documentElement.scrollWidth <= innerWidth], phone), [true, true])
      if (phone && list === 'dm') {
        const bars = (away) => p.waitForFunction((away) => (document.querySelector('.spool-shell').dataset.mobileStripHidden === '1') === away, { timeout: 5000 }, away).then(() => true, () => false)
        await swipeUp(p)
        same(`${at} a swipe takes the bars away, a typed letter brings them back`, [await bars(true), await p.keyboard.type('n'), await bars(false)], [true, null, true])
        await p.keyboard.press('Escape')
      }
      await field.type(text)
      await p.keyboard.press('Enter')
      await p.waitForFunction((open) => location.pathname.startsWith(open), { timeout: 15000 }, open).catch(() => null)
      same(`${at} Enter opens the first row`, await p.evaluate(() => decodeURIComponent(location.pathname)), open + held[0])
      await p.close()
    }
  }
} finally {
  await browser.close()
  await server.stop()
}
console.log(bad ? `FAIL: ${bad} checks failed` : 'all checks passed')
process.exit(bad ? 1 : 0)
