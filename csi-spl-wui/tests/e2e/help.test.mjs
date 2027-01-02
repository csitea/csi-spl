// W14 (spec 047, SPL-1169): help reachable in 1 click. The ? at the foot of
// the left rail opens /help (the index of csi-spl-doc/doc/help, rendered);
// a sibling link opens the page in the app; an unknown page says so; the
// sign-in page links the help too; on a phone the ? ends the section strip,
// which rolls endlessly, so the phone test swipes to it and taps it by touch.
//
// Control: before W14 there is no [data-testid=help-open] (0 clicks reach help).
//
// SPL-10421: a generated document holds the whole article without JavaScript,
// and with it the reader sees that text once, never an empty pane in between.
//
// Run:
//   pnpm run test:e2e help
//   BASE_URL=<generated bundle> pnpm run test:e2e help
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

const rendered = (p) => p.waitForSelector('[data-test=help-content] [data-testid=md-block][data-rendered=true]', { timeout: 15000 }).then(() => true, () => false)
const content = (p) => p.$eval('[data-test=help-content]', (el) => ({ page: el.getAttribute('data-page'), h1: el.querySelector('h1')?.textContent || '', text: el.textContent || '' }))

/** A document as a reader with no JavaScript gets it: no head, script or style, no tags. */
const plain = (html) => html.replace(/<(head|script|style|noscript|template)\b[\s\S]*?<\/\1>|<[^>]+>/g, ' ').replace(/\s+/g, ' ')

async function staticDocuments(base) {
  const doc = async (path) => (await fetch(base + path)).text()
  const agent = await doc('/help/connect-an-agent')
  ok('no JavaScript: the first heading', /<h1[^>]*>Connect an Agent<\/h1>/.test(agent))
  ok('no JavaScript: a sentence of the last section', plain(agent).includes('act as the agent user ('))
  ok('no JavaScript: its table, its code and a link', /<table>/.test(agent) && /<pre[^>]*><code/.test(agent) && agent.includes('href="/help/how-to-post"'))
  ok('no JavaScript: no host token left', !/\{\{(api|site)\}\}/.test(agent))
  const { pages } = await (await fetch(base + '/help-md/pages.json')).json()
  const index = await doc('/help')
  ok('no JavaScript: /help links every page the app lists', pages.filter((p) => p.slug !== 'notes').every((p) => index.includes(`href="/help/${p.slug}"`)), pages.length)
  const bare = []
  for (const p of pages) if (!/<article><h1/.test(await doc('/help/' + p.slug))) bare.push(p.slug)
  ok('no JavaScript: every page has its article', !bare.length, bare)
}

/** With JavaScript: each frame shows the article, at the end once, and the scroll offset stays. */
async function takeover(browser, base, viewport) {
  const p = await browser.newPage()
  const noise = []
  p.on('console', (m) => { if (/hydrat|mismatch/i.test(m.text())) noise.push(m.text()) })
  await p.setViewport(viewport)
  await p.evaluateOnNewDocument(() => {
    window.frames_ = []
    const tick = () => {
      const old = document.querySelector('#help-static article')
      const own = document.querySelector('[data-test=help-content] h1')
      if (old && !window.scrolled_) { window.scrolled_ = true; for (const el of [old, old.parentElement]) el.scrollTop = 400 }
      if (document.querySelector('#teleports')) window.frames_.push(Number(Boolean(old)) + Number(Boolean(own)))
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  })
  await p.goto(base + '/help/connect-an-agent', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await rendered(p)
  const at = await p.evaluate(() => {
    const own = document.querySelector('[data-test=help-content]')
    return { frames: [...new Set(window.frames_)], left: Boolean(document.querySelector('#help-static')), y: Math.max(own.scrollTop, own.closest('.feed-body').scrollTop) }
  })
  ok(`${viewport.width} px: every frame shows the article exactly once`, at.frames.length === 1 && at.frames[0] === 1 && !at.left, at)
  ok(`${viewport.width} px: the scroll offset stays`, at.y === 400, at.y)
  ok(`${viewport.width} px: no hydration warning`, !noise.length, noise)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  if (!server.started) { /* `nuxi dev` prerenders nothing */
    console.log('-- the generated documents')
    await staticDocuments(server.base)
    await takeover(browser, server.base, { width: 1280, height: 800 })
    await takeover(browser, server.base, { width: 390, height: 740, isMobile: true, hasTouch: true })
  }
  console.log('-- 1280x800')
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const open = await p.waitForSelector('[data-testid=help-open]', { visible: true, timeout: 15000 }).catch(() => null)
  ok('the left rail carries a Help entry', Boolean(open))
  if (open) {
    const label = await open.evaluate((el) => el.getAttribute('aria-label'))
    ok('it is named for assistive tech', label === 'Help', label)
    await open.click()
    await p.waitForFunction(() => location.pathname === '/help', { timeout: 10000 }).catch(() => {})
    ok('one click lands on /help', new URL(p.url()).pathname === '/help', p.url())
    ok('the help index renders as markdown', await rendered(p))
    const c = await content(p)
    ok('it is the doc/help index', c.page === 'index' && /Help Center/.test(c.h1), c.h1)
    const nav = await p.$$eval('[data-test=help-nav] a', (as) => as.map((a) => a.textContent.trim()))
    ok('the page list names every help page', nav.length >= 12 && nav.includes('Getting Started with Spool'), nav.length)
    /* a sibling link (./getting-started.md) opens in the app, same tab */
    const link = await p.$('[data-test=help-content] a[href="/help/getting-started"]')
    ok('a ./x.md link became the /help/x route', Boolean(link))
    if (link) {
      await link.click()
      await p.waitForFunction(() => location.pathname === '/help/getting-started', { timeout: 10000 }).catch(() => {})
      ok('it opens in this tab', new URL(p.url()).pathname === '/help/getting-started', p.url())
      await p.waitForFunction(() => document.querySelector('[data-test=help-content]')?.getAttribute('data-page') === 'getting-started', { timeout: 10000 }).catch(() => {})
      ok('the page renders', await rendered(p))
      const g = await content(p)
      ok('it is Getting Started', /Getting Started/.test(g.h1), g.h1)
      const host = new URL(server.base).host
      ok('the host is fixed: this site\'s own, no per-tenant address, no token left', !/<tenant/.test(g.text) && g.text.includes(host) && !g.text.includes('{{'), host)
      ok('it says to ask the admin for an invite', /ask your admin for an invite/.test(g.text))
    }
  }
  await p.goto(server.base + '/help/no-such-page', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  ok('an unknown page says so', Boolean(await p.waitForSelector('[data-test=help-missing]', { timeout: 10000 }).catch(() => null)))

  await p.goto(server.base + '/login', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const lh = await p.waitForSelector('[data-test=login-help]', { visible: true, timeout: 10000 }).catch(() => null)
  ok('the sign-in page links the help', Boolean(lh))
  if (lh) ok('to /help', (await lh.evaluate((a) => new URL(a.href).pathname)) === '/help')
  await p.close()

  console.log('-- 390x740 phone')
  const m = await browser.newPage()
  await m.setViewport({ width: 390, height: 740, isMobile: true, hasTouch: true })
  await m.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const mo = await m.waitForSelector('[data-testid=help-open]', { visible: true, timeout: 15000 }).catch(() => null)
  const box = mo ? await mo.boundingBox() : null
  ok('the phone strip carries Help, a 44 px target', Boolean(box && box.width >= 44 && box.height >= 44), box)
  if (mo) {
    /* CLE-77922: the phone strip rolls endlessly (CLE-77886, [copy][real][copy],
       its scroll held in the middle half), so Help may sit off-screen at load
       and centring the real one makes the strip wrap a copy width - which is
       why ElementHandle.tap() on it found nothing clickable. A phone user
       swipes until a Help (real or copy, both link /help) is in view and taps
       that: do the same, a swipe step at a time, then a touch at its centre. */
    const spot = async () => m.evaluate(() => {
      const rail = document.querySelector('[data-testid=sidebar-rail]')
      const rb = rail.getBoundingClientRect()
      for (const h of document.querySelectorAll('.sidebar-rail__help')) {
        const r = h.getBoundingClientRect()
        if (r.width && r.left >= Math.max(rb.left, 0) && r.right <= Math.min(rb.right, window.innerWidth)) {
          return { x: r.left + r.width / 2, y: r.top + r.height / 2, real: h.getAttribute('data-testid') === 'help-open' }
        }
      }
      return null
    })
    let at = await spot()
    for (let i = 0; !at && i < 60; i++) {
      await m.evaluate(() => { document.querySelector('[data-testid=sidebar-rail]').scrollLeft += 40 })
      await new Promise((r) => setTimeout(r, 50))
      at = await spot()
    }
    ok('a swipe along the strip brings Help into view', Boolean(at), at)
    if (at) await m.touchscreen.tap(at.x, at.y)
    await m.waitForFunction(() => location.pathname === '/help', { timeout: 10000 }).catch(() => {})
    ok('one tap lands on /help', new URL(m.url()).pathname === '/help', m.url())
    ok('the index renders on a phone', await rendered(m))
    const sw = await m.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)
    ok('no sideways scroll on a phone', sw)
  }
  await m.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `help: ${failed} FAILED` : `help: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
