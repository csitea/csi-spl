// SPL-9796: on a phone a number or a word in a table of a blog post is never
// broken in the middle. `.bpost__body` breaks anywhere, which a long web
// address in running text needs, and its table cells took that over ("4,47/8"
// in a 5-column table at 390 px). In a fresh browser context (signed out):
//   - in every language of the build, at 360 and 390 px and on a computer,
//     each number and each word of a table cell is drawn on one line, in the
//     post's own tables and in a 5-column table this test puts in the body;
//   - a table wider than the screen scrolls inside its own box, the page
//     never sideways; he starts at the right;
//   - a table that fits (one column) has nothing to scroll;
//   - in every theme the same;
//   - a long web address in running text still wraps.
// The 5-column table is the test's own, made by the blog's own renderer, so
// the test does not wait for a post that holds one.
// BLOG_TABLES_SHOTS=<dir> saves a phone screenshot in en, fi, he and de.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e blog-tables
import { readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { markdownToHtml } from '../../src/utils/markdown.mjs'
import { THEME_IDS } from '../../src/utils/theme.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.BLOG_TABLES_SHOTS || ''
const PHONES = [360, 390]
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* the header words of the 5-column table: long ones in fi and de, Hebrew in he */
const HEADS = {
  en: ['Commit kind', 'Count', 'Issue / label', 'Opened', 'Done'],
  fi: ['Commit-laji', 'Määrä', 'Käyttöoikeustarkastus', 'Avattu', 'Valmis'],
  de: ['Commit-Art', 'Anzahl', 'Zugriffsberechtigung', 'Geöffnet', 'Erledigt'],
  he: ['סוג קומיט', 'כמות', 'משימה / תווית', 'נפתחו', 'הושלמו'],
}
const wideTable = (lang) => [
  `| ${(HEADS[lang] || HEADS.en).join(' | ')} |`,
  '|---|---:|---|---:|---:|',
  '| `fix` | 4,478 | `issue` (kind) | 9,614 | 6,720 |',
  '| `refactor` | 1,179 | `epic` / `feature` (kind) | 1,391 | 1,247 |',
].join('\n')
const LONG_URL = `https://example.com/${'averylongpathsegment'.repeat(8)}`
const added = (lang) => `<div data-t="wide">${markdownToHtml(wideTable(lang))}</div>`
  + `<div data-t="one">${markdownToHtml('| Count |\n|---:|\n| 4,478 |')}</div>`
  + `<div data-t="url">${markdownToHtml(LONG_URL)}</div>`

/** What the body's tables look like now: the broken numbers and words, the scroll boxes, the page's overflow. */
function measure() {
  const body = document.querySelector('[data-test=blog-post-body]')
  const lines = (node, from, to) => {
    const r = document.createRange()
    r.setStart(node, from)
    r.setEnd(node, to)
    return new Set([...r.getClientRects()].filter((x) => x.width > 0).map((x) => Math.round(x.top))).size
  }
  const broken = []
  for (const cell of body.querySelectorAll('th, td')) {
    const walk = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT)
    for (let n = walk.nextNode(); n; n = walk.nextNode()) {
      for (const m of n.data.matchAll(/\d[\d.,:]*|[\p{L}\p{M}]+/gu)) if (lines(n, m.index, m.index + m[0].length) > 1) broken.push(m[0])
    }
  }
  const box = (sel) => {
    const el = body.querySelector(`${sel} table`)
    const rtl = getComputedStyle(el).direction === 'rtl'
    const start = Math.round(rtl ? body.getBoundingClientRect().right - el.rows[0].cells[0].getBoundingClientRect().right : el.rows[0].cells[0].getBoundingClientRect().left - body.getBoundingClientRect().left)
    el.scrollLeft = rtl ? -9999 : 9999
    const moved = Math.abs(el.scrollLeft)
    el.scrollLeft = 0
    return { over: el.scrollWidth - el.clientWidth, moved, start, past: Math.round(el.getBoundingClientRect().width - body.getBoundingClientRect().width) }
  }
  const url = body.querySelector('[data-t=url] p')
  const root = document.documentElement
  const page = document.querySelector('[data-test=blog-page]')
  return {
    broken, tables: body.querySelectorAll('table').length, wide: box('[data-t=wide]'), one: box('[data-t=one]'),
    urlLines: Math.round(url.getBoundingClientRect().height / parseFloat(getComputedStyle(url).lineHeight)),
    urlPast: url.scrollWidth - url.clientWidth,
    pageOver: Math.max(root.scrollWidth - root.clientWidth, page.scrollWidth - page.clientWidth),
  }
}

/** The post of `lang` with this test's tables added at the end of its body. */
async function openPost(p, lang, id) {
  await p.goto(`${server.base}${lang === 'en' ? '' : `/${lang}`}/blog/${id}`, { waitUntil: 'load', timeout: NAV_TIMEOUT })
  /* the titles are made jumpable after mount: from then on the app leaves the body alone */
  await p.waitForSelector('[data-test=blog-post-body] .bpost__jump', { timeout: 15000 })
  await p.$eval('[data-test=blog-post-body]', (el, html) => el.insertAdjacentHTML('beforeend', html), added(lang))
  await p.evaluate(() => document.fonts.ready.then(() => true))
}

function checkPhone(label, m) {
  ok(`${label}: every number and word of ${m.tables} tables is whole`, m.tables >= 2 && m.broken.length === 0, m.broken.slice(0, 8))
  ok(`${label}: the page does not scroll sideways`, m.pageOver <= 0, m.pageOver)
  ok(`${label}: a table is no wider than the text, a wider one scrolls to its end in its own box`, m.wide.past <= 0 && m.wide.start <= 4 && Math.abs(m.wide.moved - m.wide.over) <= 1, m.wide)
  ok(`${label}: a one-column table has nothing to scroll`, m.one.over <= 0 && m.one.past <= 0, m.one)
  ok(`${label}: a long web address in the text still wraps`, m.urlLines > 1 && m.urlPast <= 0, { lines: m.urlLines, past: m.urlPast })
}

async function everyLanguage(p, index) {
  let scrolled = 0
  for (const lang of languages(index)) {
    const id = await postToOpen(index, lang)
    if (!id) { ok(`${lang}: the build has a post with a section title`, false, (index.locales[lang] ?? []).map((e) => e.id)); continue }
    await openPost(p, lang, id)
    for (const width of PHONES) {
      await p.setViewport({ width, height: 844 })
      const m = await p.evaluate(measure)
      checkPhone(`${lang} ${width} px`, m)
      if (m.wide.over > 0) scrolled++
      if (SHOTS && HEADS[lang]) {
        await p.$eval('[data-t=wide]', (el) => el.scrollIntoView({ block: 'center' }))
        await p.screenshot({ path: `${SHOTS}/blog-tables-${lang}-${width}.png` })
      }
    }
    await p.setViewport({ width: 1280, height: 800 })
    const m = await p.evaluate(measure)
    ok(`${lang} computer: whole, and no table scrolls`, m.broken.length === 0 && m.wide.over <= 0 && m.pageOver <= 0, { broken: m.broken.slice(0, 8), wide: m.wide, page: m.pageOver })
  }
  /* else the scroll checks above proved nothing */
  ok('the 5-column table was wider than the phone in some language', scrolled > 0, scrolled)
}

/** The app's languages, with or without a post in this build, and the blog's own (de) once it has one. */
function languages(index) {
  const app = readdirSync(new URL('../../i18n/locales/', import.meta.url)).filter((f) => f.endsWith('.json')).map((f) => f.slice(0, -5))
  return [...new Set([...app, ...Object.keys(index.locales)])].sort()
}

/**
 * A post of `lang` with a section title (openPost waits for one), one with a
 * table of its own first. A build may hold none with a table: in CI's shallow
 * clone every post counts on one day and the cap leaves most out; the tables
 * openPost adds are then the ones measured. '' when no post has a title.
 */
async function postToOpen(index, lang) {
  let titled = ''
  for (const e of index.locales[lang] ?? []) {
    const html = await fetch(`${server.base}/blog-md/${lang}/${e.id}.html`).then((r) => (r.ok ? r.text() : ''), () => '')
    if (!/<h[234][\s>]/.test(html)) continue
    if (/<table[\s>]/.test(html)) return e.id
    titled ||= e.id
  }
  return titled
}

async function everyTheme(p, index) {
  const id = await postToOpen(index, 'en')
  if (!id) { ok('themes: the build has an en post with a section title', false); return }
  await openPost(p, 'en', id)
  await p.setViewport({ width: 390, height: 844 })
  for (const theme of THEME_IDS) {
    await p.evaluate((t) => { document.documentElement.dataset.theme = t }, theme)
    const m = await p.evaluate(measure)
    ok(`theme ${theme}: whole, no sideways page scroll`, m.broken.length === 0 && m.pageOver <= 0, { broken: m.broken.slice(0, 8), page: m.pageOver })
  }
}

const server = await startServer()
const browser = await launch()
try {
  const index = await fetch(server.base + '/blog-md/index.json').then((r) => r.json())
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await everyLanguage(p, index)
  await everyTheme(p, index)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `blog-tables: ${failed} FAILED` : `blog-tables: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
