// The built page in a real Chrome at phone and desktop width: what happy-dom
// cannot see (layout, focus, the list's place). Run: pnpm run build && pnpm run test:e2e
import puppeteer from 'puppeteer-core'
import { preview } from 'vite'

const server = await preview({ preview: { host: '127.0.0.1', port: 0 } })
const url = `http://127.0.0.1:${server.httpServer.address().port}/polyglot/`
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', args: ['--no-sandbox'] })
let failed = 0
const check = (name, got, want = true) => {
  const ok = got === want
  if (!ok) failed++
  console.log(ok ? 'ok  ' : 'FAIL', name, ok ? '' : `got ${got}, want ${want}`)
}

async function run(width) {
  const page = await (await browser.createBrowserContext()).newPage()
  page.setDefaultTimeout(5000)
  page.on('pageerror', e => check(`${width}: page error`, e.message, ''))
  await page.setViewport({ width, height: 800 })
  const answer = await page.goto(url)
  if (!answer.ok()) throw new Error(`${url}: ${answer.status()}`)
  // Waits until the first row shows this pair; a wrong pair ends the run with a timeout.
  const showing = pair => page.waitForFunction(
    p => [...document.querySelectorAll('tbody td')].slice(0, 2).map(c => c.lang).join('>') === p, {}, pair)

  await showing('en>nl')
  const [, to] = await page.$$('.picker__input')
  await to.click()
  await page.keyboard.type('bulg')
  await page.waitForFunction(() => document.querySelectorAll('.picker__option').length === 1)
  await page.keyboard.press('Enter')
  await showing('en>bg')
  await page.click('.picker__button')
  await page.waitForSelector('.picker__option')
  check(`${width}: the list holds 7 languages`, (await page.$$('.picker__option')).length, 7)
  check(`${width}: the open list is inside the screen`, await page.$eval('.picker__options', e => e.getBoundingClientRect().right <= innerWidth))
  await page.keyboard.press('Escape')
  await page.click('.swap')
  await showing('bg>en')
  await page.reload()
  await showing('bg>en')
  check(`${width}: no sideways scroll`, await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  check(`${width}: the halves are side by side`, await page.$$eval('tbody td', ([a, b]) =>
    a.offsetTop === b.offsetTop && Math.abs(a.offsetWidth - b.offsetWidth) < 4))
}

try {
  for (const width of [360, 1280]) await run(width)
} finally {
  await browser.close()
  await server.close()
}
process.exit(failed ? 1 : 0)
