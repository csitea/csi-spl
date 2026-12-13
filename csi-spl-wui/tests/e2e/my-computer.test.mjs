// SPL-7851: Settings -> Keys carries "Connect my computer" - any member makes
// the ONE line that connects her own computer to this workspace. Make it:
// the line runs the site's agent-install.sh with her one-use join token in
// the environment of bash (never in the URL), bound to a box id of hers,
// and the card says the token is shown once.
//
// Control: before SPL-7851 /settings/keys has no [data-test=my-computer].
//
// Run:
//   pnpm run test:e2e my-computer
//   BASE_URL=<generated bundle> pnpm run test:e2e my-computer
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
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

const LINE = /^curl -fsSL https?:\/\/[^ ]+\/agent-install\.sh \| SPOOL_JOIN_TOKEN='spj1\.mock\.[A-Za-z0-9_-]{43}' bash -s -- --hub http:\/\/localhost:8080 --box hum-1-laptop-0001$/

const server = await startServer()
const browser = await launch()
try {
  for (const vp of [{ name: '1280', width: 1280, height: 900, mobile: false }, { name: '390', width: 390, height: 800, mobile: true }]) {
    console.log(`-- ${vp.name}`)
    const p = await browser.newPage()
    const errs = []
    p.on('pageerror', (e) => errs.push(String(e.message || e).slice(0, 200)))
    p.on('console', (m) => { if (m.type() === 'error') errs.push(m.text().slice(0, 200)) })
    /* the Keys section shows to a signed-in member only: the mock session */
    await p.evaluateOnNewDocument(() => {
      try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* opaque origin */ }
    })
    await p.setViewport({ width: vp.width, height: vp.height, isMobile: vp.mobile, hasTouch: vp.mobile })
    await p.goto(server.base + '/settings/keys', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    const card = await p.waitForSelector('[data-test=my-computer]', { timeout: NAV_TIMEOUT }).catch(() => null)
    ok('Settings -> Keys carries Connect my computer', Boolean(card), card ? undefined
      : { url: p.url(), keys: Boolean(await p.$('[data-test=settings-keys]')), tests: await p.$$eval('[data-test^=settings], [data-test^=keys]', (d) => d.slice(0, 30).map((x) => x.dataset.test)).catch(() => []), errs: errs.slice(0, 5) })
    if (!card) { await p.close(); continue }
    await p.waitForSelector('[data-test=my-computer-make]', { visible: true, timeout: 10000 }).catch(() => null)
    ok('no line before Make', !(await p.$('[data-test=my-computer-line]')))
    await p.type('[data-test=my-computer-label]', 'laptop')
    await p.click('[data-test=my-computer-make]')
    await p.waitForSelector('[data-test=my-computer-line]', { visible: true, timeout: 5000 }).catch(() => null)
    const line = await p.$$eval('[data-test=my-computer-line] .code-line .code-src', (r) => r.map((x) => x.textContent).join('\n').trim()).catch(() => '')
    ok('the line runs agent-install.sh, token in the environment, bound to her box', LINE.test(line), line.slice(0, 200))
    ok('the token is never in the URL', line !== '' && !/agent-install\.sh\?|[?&]token=/.test(line))
    ok('it says the token is shown once', Boolean(await p.$('[data-test=my-computer-once]')))
    ok('no error shown', !(await p.$('[data-test=my-computer-error]')))
    const xs = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
    ok('no horizontal page scroll', xs <= 0, xs)
    await p.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`my-computer: ${results.length - failed.length} passed, ${failed.length} failed`)
process.exit(failed.length ? 1 : 0)
