// SPL-10407 (HUM-10, t1 b2540b7c): "when I open the form the panel closes".
//
// A discussion whose card is not on the channel list's first page: its last
// post links to the form near its top (<origin>/m/<msg_id>). The link goes
// through /m/<id> and comes back to the channel, which has only its first page
// again, and the channel closed every open discussion that page does not hold.
//
// The mock pages #alerts as the hub does (`spool.mock.topic-pages`, 3 topics a
// page). At 1440 and 360 px:
//   - opened from the channel list, the Flow and a /t/<id> link (an issue's
//     discussion link), then the link clicked: the panel stays, the form is in
//     view, marked, and open to answer; Back keeps the discussion open;
//   - the card past the pages the landing reads back (20 pages): the panel stays;
//   - CONTROL: a stale ?topic= still closes while older pages are left: another
//     channel's discussion, and one that does not exist.
//
// Run: BASE_URL=<generated mock bundle> pnpm run test:e2e msg-link-form-old-topic
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.E2E_SHOTS_DIR || ''
const TASK = 'a4070000-0000-4000-8000-000000000001'
const LOBBY_TASK = 'a4070000-0000-4000-8000-000000000002'
const NO_TASK = 'a4070000-0000-4000-8000-00000000dead'
const post = (i) => `a4071000-0000-4000-8000-${String(i).padStart(12, '0')}`
const newer = (i) => `a4072000-0000-4000-8000-${String(i).padStart(12, '0')}`
const POSTS = 25
const FORM = post(3)
const LAST = post(POSTS - 1)
const LINK = `aside.live-pane article.msg[data-msg-id="${LAST}"] a.msg-link[href*="/m/${FORM}"]`
const CARD = `.spool-main article.msg[data-task-id="${TASK}"]`
const T0 = Date.parse('2026-12-20T12:00:00Z')
const at = (min) => new Date(T0 + min * 60000).toISOString()

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function rows(base, above) {
  const common = { v: 1, files: [], from: 'HUM-2', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', channel: 'alerts', parent_task_id: null }
  const body = (i) => {
    if (i === 0) return 'the long discussion'
    if (post(i) === FORM) return 'Which way?\n\n```poll\nWhich way?\n(A) The first way\n(B) The second way\n```'
    return post(i) === LAST ? `@HUM-1 the form above: ${base}/m/${FORM}` : `post ${i}\n\nmore text`
  }
  const out = [{ ...common, channel: 'lobby', msg_id: LOBBY_TASK, task_id: LOBBY_TASK, is_parent: 1, body: 'a lobby discussion', ts: at(0) }]
  for (let i = 0; i < POSTS; i++) out.push({ ...common, msg_id: i ? post(i) : TASK, task_id: TASK, is_parent: i ? 0 : 1, body: body(i), ts: at(i) })
  for (let i = 0; i < above; i++) out.push({ ...common, msg_id: newer(i), task_id: newer(i), is_parent: 1, body: `newer ${i}`, ts: at(1440 + i) })
  return out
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

const state = (p) => p.evaluate((form) => {
  const shown = (e) => Boolean(e && e.getBoundingClientRect().height > 0)
  const pane = document.querySelector('aside.live-pane')
  const el = pane && pane.querySelector(`article.msg[data-msg-id="${form}"]`)
  const box = el && el.closest('.feed-body')
  const top = shown(el) ? el.getBoundingClientRect().top : NaN
  const field = el && el.querySelector('[data-testid="poll-form"] fieldset')
  return {
    path: location.pathname,
    topic: new URLSearchParams(location.search).get('topic') || '',
    hash: location.hash.slice(1),
    pane: shown(pane),
    inView: Boolean(box && top >= box.getBoundingClientRect().top - 2 && top < Math.min(box.getBoundingClientRect().bottom, innerHeight) - 40),
    lit: Boolean(el && el.classList.contains('open-focus')),
    form: Boolean(field && !field.disabled),
  }
}, FORM)

async function until(p, pred, ms = 15000) {
  const t0 = Date.now()
  let s = await state(p)
  while (!pred(s) && Date.now() - t0 < ms) {
    await sleep(60)
    s = await state(p)
  }
  return s
}

async function open(browser, vp, base, path, above) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.setViewport(vp.size)
  await p.evaluateOnNewDocument((r) => {
    /* the mock tenant's 4 s poll reads page 1 again and would drop the pages read back; a live tab has no poll */
    const every = window.setInterval
    window.setInterval = (fn, ms, ...a) => (ms === 4000 ? 0 : every(fn, ms, ...a))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(r))
      localStorage.setItem('spool.mock.topic-pages', JSON.stringify({ size: 3 }))
    } catch { /* about:blank */ }
  }, rows(base, above))
  await p.goto(base + path, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell')
  /* a generated bundle reloads once while the shell settles (msg-deep-links.test.mjs) */
  await p.evaluate(() => { window.__formBoot = 1 })
  if (await p.waitForFunction(() => window.__formBoot !== 1, { timeout: 2000 }).then(() => true, () => false)) await p.waitForSelector('.spool-shell')
  return { ctx, p }
}

/* the discussion opened the way the reader came to it */
const OPENERS = {
  'the channel list': { path: '/channel/alerts', go: async (p) => {
    for (let i = 0; i < 100 && !(await p.$(CARD)); i++) {
      await p.evaluate(() => { const b = document.querySelector('.spool-main [data-testid=load-more]'); if (b && !b.disabled) b.click() })
      await sleep(100)
    }
    await p.$eval(CARD, (e) => { e.scrollIntoView({ block: 'center' }); e.click() })
  } },
  'the Flow': { path: '/', go: async (p) => {
    await p.waitForSelector('[data-testid=sidebar-tab-flow]', { visible: true })
    await p.click('[data-testid=sidebar-tab-flow]')
    const line = () => p.evaluate(() => {
      const e = [...document.querySelectorAll('[data-testid=sidebar-panel-flow] [data-testid=left-entry]')].find((x) => /the form above|the long discussion/.test(x.textContent))
      if (e) e.click()
      return Boolean(e)
    })
    /* the start page may still be on its way to #lobby and take the first click back */
    for (let i = 0; i < 10 && !(await state(p)).topic; i++) {
      await line()
      await until(p, (s) => s.topic === TASK, 2000)
    }
  } },
  'an issue\'s discussion link': { path: '/issues?issue=SPL-1', go: (p) => p.evaluate((t) => {
    document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/t/' + t)
  }, TASK) },
}

/* the link on screen and still, then a click (a tap on the phone) on its first line */
async function follow(p, phone) {
  if (!await p.waitForSelector(LINK, { visible: true, timeout: 15000 }).then(() => true, () => false)) return false
  let last = ''
  for (let i = 0; i < 40; i++) {
    const pt = await p.$eval(LINK, (a) => {
      a.scrollIntoView({ block: 'center' })
      const r = a.getClientRects()[0]
      const x = r.left + Math.min(r.width / 2, 20)
      const y = r.top + r.height / 2
      const hit = document.elementFromPoint(x, y)
      return { x, y, on: Boolean(hit && a.contains(hit)) }
    }).catch(() => null)
    const key = pt && pt.on ? `${Math.round(pt.x)} ${Math.round(pt.y)}` : ''
    if (key && key === last) {
      if (phone) await p.touchscreen.tap(pt.x, pt.y)
      else await p.mouse.click(pt.x, pt.y)
      return true
    }
    last = key
    await sleep(150)
  }
  return false
}

const here = (s) => s.pane && s.path.endsWith('/channel/alerts') && s.topic === TASK

const srv = await startServer()
const browser = await launch()
try {
  for (const vp of [
    { name: '1440px', phone: false, size: { width: 1440, height: 900 } },
    { name: '360px', phone: true, size: { width: 360, height: 780, isMobile: true, hasTouch: true } },
  ]) {
    for (const [from, opener] of Object.entries(OPENERS)) {
      const { ctx, p } = await open(browser, vp, srv.base, opener.path, 12)
      await opener.go(p)
      /* the open has landed: its card is read back and the pane holds still */
      await p.waitForSelector(CARD, { timeout: 15000 }).catch(() => null)
      await sleep(2000)
      const clicked = await follow(p, vp.phone)
      ok(`${vp.name} opened from ${from}: the older discussion is open and its link is on top`, clicked, await state(p))
      if (clicked) {
        let lit = false
        const got = await until(p, (s) => { lit = lit || s.lit; return s.hash === FORM && here(s) && s.inView && s.form && lit })
        /* the channel's first page and the pages read back have landed */
        await p.waitForSelector(CARD, { timeout: 15000 }).catch(() => null)
        await sleep(2500)
        const later = await state(p)
        ok(`${vp.name} opened from ${from}: the link keeps the panel, the form in view, marked, open to answer`,
          lit && later.hash === FORM && here(later) && later.inView && later.form, { lit, got, later })
        if (SHOTS) await p.screenshot({ path: `${SHOTS}/msg-link-form-${vp.name}-${from.replace(/\W+/g, '-')}.png` })
        if (from === 'the channel list') {
          await p.goBack()
          await sleep(1500)
          const back = await state(p)
          ok(`${vp.name} Back: the discussion is still open`, here(back) && back.hash !== FORM, back)
        }
      }
      await ctx.close()
    }

    /* 60 newer cards, 3 a page: the landing gives up after 10 pages, the panel does not */
    const far = await open(browser, vp, srv.base, OPENERS['the channel list'].path, 60)
    await OPENERS['the channel list'].go(far.p)
    const clicked = await follow(far.p, vp.phone)
    await until(far.p, (s) => s.hash === FORM)
    await sleep(4000)
    const s = await state(far.p)
    ok(`${vp.name} a card 20 pages down: the link keeps the panel`, clicked && here(s) && s.hash === FORM, s)
    await far.ctx.close()

    for (const [what, id] of [['another channel\'s discussion', LOBBY_TASK], ['a discussion that does not exist', NO_TASK]]) {
      const { ctx, p } = await open(browser, vp, srv.base, `/channel/alerts?topic=${id}`, 60)
      const more = await p.waitForSelector('.spool-main [data-testid=load-more]', { timeout: 15000 }).then(() => true, () => false)
      const shut = await until(p, (x) => !x.topic && !x.pane)
      ok(`${vp.name} CONTROL ?topic= of ${what}, older pages left: closes`, more && !shut.topic && !shut.pane, { more, shut })
      await ctx.close()
    }
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nmsg-link-form-old-topic: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  for (const f of failed) console.log(`  FAILED: ${f.name}`)
  process.exit(1)
}
