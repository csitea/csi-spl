// SPL-7357: /t/:id lands in the topic's channel split view, so the thread
// measured below is that view's topic pane. Before: a topic's own page
// (/t/:id) was its thread alone: the Topics list column
// went with the Topics view (owner HUM-10, t1 e4bfddb1, msg a78e06c8). On a
// phone the thread fills the screen; on a desktop the shell sidebar
// (Channels) is painted beside it and its row menus open. A channel still
// shows the sidebar. The thread title is the topic text, inside a four-side
// 1px border on the desktop and with no border on a phone (t1 83bc77ae),
// in a channel, on the home link (/?topic=) and on /t/:id.
// SPL-2807: on a cold topic open the header's lazy clip control mounts late;
// its slot is reserved, so no painted frame moves the title or the header
// (was phone title 326 -> 184 px, header 53 -> 55 px; desktop 401 -> 294 px).
//
// Run: node tests/e2e/phone-topic-header-width.test.mjs
// (starts `nuxi dev` with the mock tenant when BASE_URL is unset)
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const TOPIC = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const UNLINKED = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const TITLE = 'Review the spool WUI scaffold and keep tests green.'
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

async function waitThread(page) {
  for (let i = 0; i < 40; i++) {
    const text = await page.evaluate(() => {
      const el = document.querySelector('[data-test=topic-section] [data-test=topic-heading] .topic-heading__text')
      return el ? (el.textContent || '').replace(/\s+/g, ' ').trim() : ''
    }).catch(() => '')
    if (text === TITLE) return true
    await sleep(500)
  }
  return false
}

async function openTopic(page) {
  const url = `${srv.base}/t/${TOPIC}`
  for (let attempt = 0; attempt < 2; attempt++) {
    await page.goto(url, { waitUntil: 'domcontentloaded' })
    if (await waitThread(page)) return
  }
  throw new Error('topic title never appeared')
}

function readBrowse(page) {
  return page.evaluate(() => {
    const box = (el) => {
      if (!el) return null
      const r = el.getBoundingClientRect()
      const s = getComputedStyle(el)
      const visible = s.display !== 'none' && s.visibility !== 'hidden' && r.width > 0 && r.height > 0
      return {
        w: Math.round(r.width * 10) / 10,
        visible,
        text: (el.textContent || '').replace(/\s+/g, ' ').trim(),
      }
    }
    const shell = document.querySelector('.spool-shell')
    const root = document.querySelector('[data-test=topic-browse]')
    const title = document.querySelector('[data-test=topic-section] [data-test=topic-heading] .topic-heading__text')
    return {
      inner: window.innerWidth,
      docScroll: document.documentElement.scrollWidth,
      docClient: document.documentElement.clientWidth,
      phone: root ? root.getAttribute('data-phone') || '' : '',
      list: box(document.querySelector('[data-test=topic-browse-list]')),
      /* SPL-7357: /t/:id lands in the channel's split view; the thread is its topic pane */
      thread: box(document.querySelector('[data-test=topic-section]')),
      title: title ? (title.textContent || '').replace(/\s+/g, ' ').trim() : '',
      sidebar: box(shell ? shell.querySelector(':scope > .sidebar') : null),
      shellW: shell ? Math.round(shell.getBoundingClientRect().width * 10) / 10 : 0,
      menuW: shell
        ? Math.round(Math.max(0, ...[...shell.querySelectorAll(':scope > .sidebar [data-testid=sidebar-row-menu]')].map((n) => n.getBoundingClientRect().width)) * 10) / 10
        : 0,
      sections: document.querySelectorAll('[data-test=topic-section]').length,
    }
  })
}

const SHOT_DIR = mkdtempSync(join(tmpdir(), 'topic-border-'))
const THREADS = [
  ['channel', `/channel/lobby?topic=${TOPIC}`],
  ['home', `/?topic=${TOPIC}`],
  ['topic-view', `/t/${TOPIC}`],
]

function readThread(page) {
  return page.evaluate(() => {
    const el = document.querySelector('[data-test=topic-heading]')
    const textEl = el && el.querySelector('.topic-heading__text')
    const label = el && el.querySelector('.topic-heading__label')
    const s = el ? getComputedStyle(el) : null
    const ls = label ? getComputedStyle(label) : null
    const lr = label ? label.getBoundingClientRect() : null
    const clips = [...document.querySelectorAll('[data-clip-pane="thread"] .card-clip-ctl__opt')].filter((n) => {
      const r = n.getBoundingClientRect()
      const cs = getComputedStyle(n)
      return cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 0 && r.height > 0
    }).length
    return {
      text: textEl ? (textEl.textContent || '').replace(/\s+/g, ' ').trim() : '',
      labelText: label ? (label.textContent || '').replace(/\s+/g, ' ').trim() : '',
      labelOn: !!(ls && ls.display !== 'none' && lr && lr.width > 0 && lr.height > 0),
      border: s ? [s.borderTopWidth, s.borderRightWidth, s.borderBottomWidth, s.borderLeftWidth] : [],
      borderStyle: s ? [s.borderTopStyle, s.borderRightStyle, s.borderBottomStyle, s.borderLeftStyle] : [],
      shadow: s ? s.boxShadow : '',
      clips,
    }
  })
}

async function openThread(page, path) {
  const url = `${srv.base}${path}`
  for (let attempt = 0; attempt < 2; attempt++) {
    await page.goto(url, { waitUntil: 'domcontentloaded' })
    for (let i = 0; i < 40; i++) {
      const text = await page.evaluate(() => {
        const el = document.querySelector('[data-test=topic-heading] .topic-heading__text')
        return el ? (el.textContent || '').replace(/\s+/g, ' ').trim() : ''
      }).catch(() => '')
      if (text === TITLE) return
      await sleep(500)
    }
  }
  throw new Error(`thread title never appeared: ${path}`)
}

/* SPL-2807: every animation frame from the first painted title until the
   clip control is in: the title box and the header height, relative to the
   header. One value means nothing moved when the control mounted. */
async function clipMountFrames(width, path) {
  const phone = width < 821
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone, deviceScaleFactor: 1 })
  await p.evaluateOnNewDocument(() => {
    window.__clipFrames = []
    const tick = () => {
      const h = document.querySelector('[data-test=topic-section] header')
      const t = h && h.querySelector('[data-test=topic-heading]')
      if (t && t.textContent.trim()) {
        const tr = t.getBoundingClientRect()
        const hr = h.getBoundingClientRect()
        const clip = h.querySelector('[data-testid=card-clip-control]') ? 'clip' : 'none'
        const issues = h.querySelector('[data-test=topic-issue-chips]') ? 'issues' : 'no-issues'
        const f = `${clip} ${issues} title=${Math.round(tr.left - hr.left)},${Math.round(tr.width)}x${Math.round(tr.height)} header=${Math.round(hr.height)}`
        if (window.__clipFrames.at(-1) !== f) window.__clipFrames.push(f)
      }
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  })
  /* the shell first, then the topic with every later chunk held 400 ms, so
     the control lands after the title on every run, not only under CI load */
  await p.goto(`${srv.base}/channel/lobby`, { waitUntil: 'load' })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: 60000 })
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    if (/\/_nuxt\/.*\.(js|css)$/.test(r.url())) setTimeout(() => r.continue().catch(() => {}), 400)
    else r.continue().catch(() => {})
  })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, path)
  for (let i = 0; i < 60; i++) {
    if (await p.evaluate(() => window.__clipFrames.some((f) => f.startsWith('clip')))) break
    await sleep(250)
  }
  await sleep(500)
  const frames = await p.evaluate(() => window.__clipFrames)
  await ctx.close()
  return frames
}

const srv = await startServer()
const browser = await launch()
try {
  const page = await browser.newPage()
  page.setDefaultNavigationTimeout(60000)
  for (const width of [360, 390, 430]) {
    await page.setViewport({ width, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
    await openTopic(page)
    await sleep(300)
    const m = await readBrowse(page)
    console.log(`MEASURE ${width} phone=${m.phone} title=${JSON.stringify(m.title)} list=${Boolean(m.list)} thread=${m.thread && m.thread.visible}`)
    ok(`${width}px viewport applied`, m.inner === width, m.inner)
    ok(`${width}px the thread is the panel on screen, no topic list`, m.thread && m.thread.visible && !m.list, m)
    ok(`${width}px the title is the topic text`, m.title === TITLE, m.title)
    ok(`${width}px one topic section`, m.sections === 1, m.sections)
    ok(`${width}px no sideways scroll`, m.docScroll <= m.docClient + 1, m)
  }

  await page.setViewport({ width: 1280, height: 800, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  await openTopic(page)
  await sleep(300)
  const desk = await readBrowse(page)
  console.log(`MEASURE 1280 sidebar=${desk.sidebar && desk.sidebar.w} thread=${desk.thread && desk.thread.w} sections=${desk.sections}`)
  ok('1280px viewport applied', desk.inner === 1280, desk.inner)
  ok('1280px the thread is on screen, no topic list', !desk.list && desk.thread && desk.thread.visible, desk)
  ok('1280px the sidebar (Channels) is painted beside the thread', desk.sidebar && desk.sidebar.visible && desk.sidebar.w > 40, desk.sidebar)
  ok('1280px the thread is wider than the sidebar', desk.thread.w > desk.sidebar.w, { thread: desk.thread.w, sidebar: desk.sidebar.w })
  ok('1280px no data-topic-browse list layout hides the sidebar', desk.menuW > 0, { menuW: desk.menuW })
  const opened = await page.evaluate(() => {
    const btn = [...document.querySelectorAll('.spool-shell > .sidebar [data-testid=sidebar-row-menu]')].find((x) => x.getBoundingClientRect().width > 0)
    if (!btn) return { clicked: false }
    btn.click()
    return { clicked: true, w: Math.round(btn.getBoundingClientRect().width) }
  })
  await sleep(400)
  const panel = await page.evaluate(() => {
    const el = document.querySelector('[data-testid=sidebar-row-menu-panel]')
    if (!el) return { open: false }
    const r = el.getBoundingClientRect()
    const s = getComputedStyle(el)
    return { open: s.visibility !== 'hidden' && r.width > 0, w: Math.round(r.width), vis: s.visibility }
  })
  ok('1280px the row menu opens', opened.clicked && panel.open, { opened, panel })
  await page.keyboard.press('Escape')
  ok('1280px one topic section', desk.sections === 1, desk.sections)
  ok('1280px the title is the topic text', desk.title === TITLE, desk.title)
  ok('1280px no sideways scroll', desk.docScroll <= desk.docClient + 1, desk)

  await page.goto(`${srv.base}/channel/lobby`, { waitUntil: 'domcontentloaded' })
  let channel = { visible: false }
  for (let i = 0; i < 40; i++) {
    channel = await page.evaluate(() => {
      const el = document.querySelector('.spool-shell > .sidebar')
      if (!el) return { visible: false, path: location.pathname }
      const r = el.getBoundingClientRect()
      const s = getComputedStyle(el)
      return {
        visible: s.display !== 'none' && r.width > 0,
        w: Math.round(r.width),
        path: location.pathname,
        browse: document.querySelector('.spool-shell')?.getAttribute('data-topic-browse') || '',
      }
    })
    if (channel.visible && channel.w > 40) break
    await sleep(250)
  }
  ok('1280px the channel view still shows the sidebar', channel.visible && channel.w > 40, channel)

  const four = (b) => b.length === 4 && b.every((w) => w === '1px')
  const solid = (st) => st.length === 4 && st.every((w) => w === 'solid')
  const none = (b) => b.length === 4 && b.every((w) => w === '0px')
  for (const width of [360, 390, 430]) {
    await page.setViewport({ width, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
    for (const [name, path] of THREADS) {
      await openThread(page, path)
      await sleep(300)
      const h = await readThread(page)
      console.log(`THREAD ${width} ${name} text=${JSON.stringify(h.text)} label=${h.labelOn} border=${h.border} shadow=${h.shadow} clips=${h.clips}`)
      ok(`${width}px ${name} title has no Topic: prefix`, h.text === TITLE && !h.labelOn && !h.text.startsWith('Topic:'), h)
      const borderOk = width <= 820 ? none(h.border) : (four(h.border) && solid(h.borderStyle) && h.shadow === 'none');
      ok(`${width}px ${name} title has ${width <= 820 ? 'no border' : 'a four-side 1px border'}`, borderOk, h)
      ok(`${width}px ${name} the three clip buttons stay`, h.clips === 3, h.clips)
      if (width === 390 && name === 'channel') {
        const shot = join(SHOT_DIR, 'phone-topic-border.png')
        await page.screenshot({ path: shot })
        console.log(`SHOT ${shot}`)
      }
    }
  }

  await page.setViewport({ width: 1280, height: 800, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  for (const [name, path] of THREADS) {
    await openThread(page, path)
    await sleep(300)
    const h = await readThread(page)
    console.log(`THREAD 1280 ${name} text=${JSON.stringify(h.text)} label=${h.labelOn} border=${h.border} shadow=${h.shadow} clips=${h.clips}`)
    ok(`1280px ${name} title has no Topic: prefix`, h.text === TITLE && !h.labelOn && !h.text.startsWith('Topic:'), h)
    ok(`1280px ${name} title has a four-side 1px border`, four(h.border) && solid(h.borderStyle) && h.shadow === 'none', h)
    ok(`1280px ${name} the three clip buttons stay`, h.clips === 3, h.clips)
    if (name === 'channel') {
      const shot = join(SHOT_DIR, 'desktop-topic-border.png')
      const head = await page.$('[data-test=topic-section] header')
      if (head) await head.screenshot({ path: shot })
      else await page.screenshot({ path: shot })
      console.log(`SHOT ${shot}`)
    }
  }
  // t1 83bc77ae: a tap on the title opens no editor: nothing editable takes
  // focus and the header grows no input. Phone (390px, a touch tap) and the
  // desktop control (1280px, a click) assert the same.
  const tapTitle = async (width, touch) => {
    await page.setViewport({ width, height: width < 820 ? 844 : 800, isMobile: touch, hasTouch: touch, deviceScaleFactor: 1 })
    await openThread(page, `/t/${TOPIC}`)
    await sleep(300)
    const sel = '[data-test=topic-heading] .topic-heading__text'
    /* text fields only: the header's clip control is radio buttons */
    const fields = () => page.evaluate(() => {
      const box = document.querySelector('[data-test=topic-heading]')?.closest('header')
      const text = 'input:not([type=radio]):not([type=checkbox]):not([type=button]), textarea, [contenteditable=""], [contenteditable=true]'
      return box ? box.querySelectorAll(text).length : -1
    })
    const before = await fields()
    if (touch) await page.tap(sel)
    else await page.click(sel)
    await sleep(500)
    const editing = await page.evaluate(() => {
      const a = document.activeElement
      return !!(a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA' || a.isContentEditable))
    })
    return { editing, before, after: await fields() }
  }
  for (const [width, touch] of [[390, true], [1280, false]]) {
    const e = await tapTitle(width, touch)
    ok(`${width}px tap on topic title does not open an editor`, !e.editing && e.before === 0 && e.after === 0, e)
  }

  await page.close()

  for (const width of [390, 1440]) {
    for (const [name, path] of THREADS.slice(0, 2)) {
      const frames = await clipMountFrames(width, path)
      const parsed = frames.map((f) => {
        const [, clip, issues, title, header] = f.match(/^(\S+) (\S+) (title=\S+) (header=\S+)$/) || []
        return { clip, issues, title, header }
      })
      const geo = [...new Set(parsed.map((p) => `${p.title} ${p.header}`))]
      const titles = [...new Set(parsed.map((p) => p.title))]
      const hdrNoIssues = [...new Set(parsed.filter((p) => p.issues === 'no-issues').map((p) => p.header))]
      console.log(`CLIP-MOUNT ${width} ${name} ${frames.join(' | ')}`)
      ok(`${width}px ${name} the clip control mounted`, frames.some((f) => f.startsWith('clip ')), frames)
      if (width >= 821) {
        /* Desktop: pills match the 18 px slot, so neither title nor header height moves */
        ok(`${width}px ${name} the title and header height stay put while the clip control mounts`, geo.length === 1, frames)
      } else {
        /* SPL-7662: on a 390 px phone, TOPIC has a linked issue whose owner-placed
           row-2 controls (right of prio + 5 mm gap + single chip + NOK) plus the
           109 px clip control exceed the 354 px row width and wrap clip (and the
           44 px LazyTopicLoopsEntry) onto line 2 once issues load (reserving a 2nd
           line unconditionally would break the 44 px 1-line phone row on unlinked
           topics). The title still never moves, and mounting clip adds 0 px before
           issues wrap row 2 (full phone height stability is guarded on UNLINKED below). */
        const stable = titles.length === 1 && hdrNoIssues.length <= 1
        ok(`${width}px ${name} the title stays put and the clip mount adds no height`, stable, frames)
      }
    }
  }
  /* SPL-2807 on phone without linked issues: both title and header height stay put */
  {
    const frames = await clipMountFrames(390, `/channel/lobby?topic=${UNLINKED}`)
    const geo = [...new Set(frames.map((f) => f.replace(/^\S+ \S+ /, '')))]
    console.log(`CLIP-MOUNT 390 unlinked ${frames.join(' | ')}`)
    ok('390px unlinked the clip control mounted', frames.some((f) => f.startsWith('clip ')), frames)
    ok('390px unlinked the title and header height stay put while the clip control mounts', geo.length === 1, frames)
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nphone-topic-header-width: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  for (const f of failed) console.log(`  FAILED: ${f.name}`)
  process.exit(1)
}
