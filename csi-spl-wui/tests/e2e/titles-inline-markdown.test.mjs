// Collapsed topic titles in the channel topic list (`titles` clip mode) render
// inline markdown (bold, italic, inline code, links) via the same sanitized
// MessageRuns renderer as expanded cards, keep block syntax flattened to one
// line, keep hostile HTML/schemes as text, and let link clicks open the link
// without stealing or triggering topic-open.
//
// Run against the generated bundle:
//   BASE_URL=<generated bundle> node tests/e2e/titles-inline-markdown.test.mjs
// Or let the test launch nuxt dev / server:
//   node tests/e2e/titles-inline-markdown.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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

async function signInAndOpen(p, base, vp) {
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({
        hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1',
      }))
    } catch { /* private mode */ }
  })
  await p.setViewport(vp)
  const resp = await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!resp || !resp.ok()) throw new Error(`goto failed: ${resp ? resp.status() : 'no response'}`)
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(500)
  await p.waitForFunction(
    () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')),
    { timeout: NAV_TIMEOUT },
  )
}

async function seedTopics(p, ch) {
  return p.evaluate(async (ch) => {
    const app = document.querySelector('#__nuxt').__vue_app__
    const store = app.config.globalProperties.$pinia._s.get('channel')
    await store.createChannel(ch).catch(() => {})
    await app.config.globalProperties.$router.push('/channel/' + ch)
    await new Promise((r) => setTimeout(r, 400))
    store.refresh = async () => {}

    const mInline = await store.send(
      '# **Bold title** and *italic* with `inline_code` and [Docs](https://example.com/docs)',
      undefined, undefined, undefined, 1,
    )
    const mXss = await store.send(
      '<img src=x onerror=alert(1)> [bad](javascript:alert(1)) **safe**',
      undefined, undefined, undefined, 1,
    )
    const mLongUrl = await store.send(
      'Check [the release guide](https://example.com/very/long/path/that/exceeds/ninety/characters/easily) now',
      undefined, undefined, undefined, 1,
    )
    return { inlineId: mInline.msg_id, xssId: mXss.msg_id, longUrlId: mLongUrl.msg_id }
  }, ch)
}

async function runCase(browser, base, { tag, width, height }) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)

  await signInAndOpen(p, base, { width, height })
  const ids = await seedTopics(p, `tmd-${tag}`)

  await p.waitForSelector(`[data-msg-id="${ids.inlineId}"]`, { timeout: 10000 })
  await p.click('[data-testid=card-clip-titles]')
  await p.waitForFunction(
    (id) => Boolean(document.querySelector(`.spool-main [data-msg-id="${id}"] [data-testid=card-title]`)),
    { timeout: 10000 },
    ids.inlineId,
  )
  await sleep(200)

  const snap = await p.evaluate((ids) => {
    const readCard = (id) => {
      const card = document.querySelector(`.spool-main article.msg[data-msg-id="${id}"]`)
      const title = card?.querySelector('[data-testid=card-title]')
      const txt = title?.querySelector('.msg-title__text')
      const rect = title?.getBoundingClientRect()
      const lh = title ? parseFloat(getComputedStyle(title).lineHeight) || 20 : 20
      const link = txt?.querySelector('a.msg-link')
      return {
        found: Boolean(title),
        text: txt?.textContent || '',
        strong: txt?.querySelector('strong')?.textContent || '',
        em: txt?.querySelector('em')?.textContent || '',
        code: txt?.querySelector('code.code-inline')?.textContent || '',
        linkText: link?.textContent || '',
        linkHref: link?.getAttribute('href') || '',
        blocks: txt ? txt.querySelectorAll('h1, h2, h3, h4, ul, ol, li, blockquote, pre').length : -1,
        imgs: txt ? txt.querySelectorAll('img').length : -1,
        jsLinks: txt ? txt.querySelectorAll('a[href^="javascript:"]').length : -1,
        height: rect ? Math.round(rect.height) : 0,
        lh,
      }
    }
    return {
      inline: readCard(ids.inlineId),
      xss: readCard(ids.xssId),
      longUrl: readCard(ids.longUrlId),
    }
  }, ids)

  ok(`${tag}: collapsed card renders bold, italic, code and link without block elements`,
    snap.inline.found &&
    snap.inline.strong === 'Bold title' &&
    snap.inline.em === 'italic' &&
    snap.inline.code === 'inline_code' &&
    snap.inline.linkText === 'Docs' &&
    snap.inline.linkHref === 'https://example.com/docs' &&
    snap.inline.blocks === 0 &&
    snap.inline.height <= snap.inline.lh * 1.8,
    snap.inline)

  ok(`${tag}: hostile HTML and javascript: links stay literal text`,
    snap.xss.found &&
    snap.xss.imgs === 0 &&
    snap.xss.jsLinks === 0 &&
    snap.xss.strong === 'safe' &&
    snap.xss.text.includes('<img src=x onerror=alert(1)>') &&
    snap.xss.text.includes('[bad](javascript:alert(1))'),
    snap.xss)

  ok(`${tag}: link with long URL keeps full href while visible title stays <= 91 chars`,
    snap.longUrl.found &&
    snap.longUrl.linkText === 'the release guide' &&
    snap.longUrl.linkHref === 'https://example.com/very/long/path/that/exceeds/ninety/characters/easily' &&
    [...snap.longUrl.text].length <= 91,
    snap.longUrl)

  // Clicking the link inside a collapsed title must not open the topic pane
  // (prevent the external tab load after MessageRuns' @click.stop runs)
  const linkSel = `.spool-main article.msg[data-msg-id="${ids.inlineId}"] [data-testid=card-title] a.msg-link`
  if (snap.inline.linkText) {
    await p.evaluate((sel) => {
      document.querySelector(sel)?.addEventListener('click', (e) => e.preventDefault(), { once: true })
    }, linkSel)
    await p.click(linkSel)
    await sleep(250)
    const openedAfterLink = await p.evaluate(() => Boolean(document.querySelector('aside[data-pane=topic]')))
    ok(`${tag}: clicking a link in collapsed title does not open the topic`, !openedAfterLink)
  } else {
    ok(`${tag}: clicking a link in collapsed title does not open the topic`, false, 'no link rendered')
  }

  // Clicking non-link title text opens the topic pane
  if (snap.inline.strong) {
    await p.click(`.spool-main article.msg[data-msg-id="${ids.inlineId}"] [data-testid=card-title] strong`)
    await p.waitForSelector('aside[data-pane=topic]', { timeout: 10000 })
    const openedAfterText = await p.evaluate(() => Boolean(document.querySelector('aside[data-pane=topic]')))
    ok(`${tag}: clicking collapsed title text opens the topic`, openedAfterText)
  } else {
    ok(`${tag}: clicking collapsed title text opens the topic`, false, 'no strong rendered')
  }

  ok(`${tag}: zero page errors`, errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await runCase(browser, server.base, { tag: 'desktop', width: 1280, height: 800 })
  await runCase(browser, server.base, { tag: 'phone', width: 390, height: 844 })
} finally {
  await browser.close()
  await server.stop()
}

const bad = results.filter((r) => !r.ok)
if (bad.length) {
  console.error(`\nFAILED ${bad.length}/${results.length}`)
  process.exit(1)
}
console.log(`\nPASS ${results.length}/${results.length}`)
