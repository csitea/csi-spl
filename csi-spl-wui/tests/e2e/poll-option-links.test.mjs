// SPL-9212 (owner HUM-10, csitea 4d6d2bf6, msgs fe3f61d8, b97d8aff): every
// link in a poll form is CLICKABLE, the checkbox and the link on the SAME
// line, no second list. Before SPL-9212 PollForm.vue rendered option text as
// plain text: a bare URL or a `[label](url)` link did not open.
//
// In Chrome, on the mock tenant, a checkbox form is seeded into the feed,
// options `[N1] [Software Engineers, Agentic AI](https://example.com/1)`:
//   1. each option renders one <a href> on its own option line, target
//      _blank, rel noopener noreferrer; a bare URL is a link too; so is a
//      link in the question
//   2. the link is keyboard focusable (tabIndex 0)
//   3. control: a click on an option's key (outside the link) checks it
//   4. a real mouse click on the link opens a new tab and leaves its option
//      UNCHECKED and posts no answer
//   5. 1440 and 390 px: the link sits on the checkbox's row (same line box);
//      SHOT_DIR=<dir> saves a screenshot of the form at each width
//
// Run:
//   pnpm run test:e2e poll-option-links
//   BASE_URL=<generated bundle> pnpm run test:e2e poll-option-links   # what CI does
import { createRequire } from 'node:module'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/alerts'
const SETTLE_MS = 1500
const SHOT_DIR = process.env.SHOT_DIR || ''

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const POLL = [
  'Gigs to apply for',
  '',
  '```poll',
  'Which gigs? See [the list](https://example.com/list)',
  '[N1] [Software Engineers, Agentic AI](https://example.com/1)',
  '[N2] [Platform Engineer, Kubernetes](https://example.com/2)',
  '[N3] Data engineer https://example.com/3',
  '```',
].join('\n')

async function open(browser, width) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport({ width, height: 900 })
  await p.goto(server.base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('.spool-main article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    const session = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })
  })
  return { p, errors }
}

/* the form as a topic root in the feed; -> the form's selector and its id */
async function seedPoll(p, body) {
  const id = await p.evaluate((body) => {
    const channel = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel')
    const id = crypto.randomUUID()
    const row = { v: 1, msg_id: id, task_id: crypto.randomUUID(), ts: new Date(Date.now() - 60e3).toISOString(), from: 'CLE-07', to: '@channel', kind: 'note', body, files: [], channel: channel.active || 'alerts', parent_task_id: null, is_parent: 1 }
    try {
      const extra = JSON.parse(localStorage.getItem('spool.mock.extra-messages') || '[]')
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify([...extra, row]))
    } catch { /* private mode */ }
    channel.messages = [...channel.messages, row]
    return id
  }, body)
  const form = `.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-form]`
  await p.waitForSelector(form, { timeout: 15000 })
  await p.evaluate((form) => document.querySelector(form).scrollIntoView({ block: 'center' }), form)
  return { id, form }
}

function answers(p, id) {
  return p.evaluate((id) => {
    const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia
    return (pinia.state.value.channel.messages || []).map((m) => String(m.body || '')).filter((b) => b.includes(`Poll: ${id}`) && !/^Chat:/m.test(b))
  }, id)
}

function shape(p, form) {
  return p.evaluate((form) => {
    const opts = [...document.querySelectorAll(`${form} [data-testid=poll-option]`)]
    const legend = document.querySelector(`${form} legend a[data-testid=poll-link]`)
    return {
      legend: legend ? legend.getAttribute('href') : '',
      options: opts.map((o) => {
        const links = [...o.querySelectorAll('a[data-testid=poll-link]')]
        const a = links[0]
        const box = o.querySelector('input').getBoundingClientRect()
        const r = a ? a.getClientRects()[0] : null
        return {
          key: o.dataset.pollKey,
          n: links.length,
          href: a ? a.getAttribute('href') : '',
          text: a ? a.textContent.trim() : '',
          target: a ? a.target : '',
          rel: a ? a.rel : '',
          tab: a ? a.tabIndex : -1,
          /* the link's first line box overlaps the checkbox row vertically */
          sameLine: Boolean(r) && r.top < box.bottom && r.bottom > box.top,
        }
      }),
    }
  }, form)
}

const checked = (p, form, key) => p.evaluate((form, key) => document.querySelector(`${form} [data-testid=poll-option][data-poll-key=${key}] input`).checked, form, key)

async function rendersLinks(browser, width) {
  const { p, errors } = await open(browser, width)
  const { id, form } = await seedPoll(p, POLL)
  const s = await shape(p, form)
  const [n1, n2, n3] = s.options
  ok(`${width}px: each option holds exactly one <a href> (N1, N2 markdown, N3 bare)`, s.options.length === 3 && s.options.every((o) => o.n === 1), s.options)
  ok(`${width}px: N1 link = its label, href https://example.com/1`, n1?.href === 'https://example.com/1' && n1?.text === 'Software Engineers, Agentic AI', n1)
  ok(`${width}px: N2 and N3 hrefs`, n2?.href === 'https://example.com/2' && n3?.href === 'https://example.com/3', [n2?.href, n3?.href])
  ok(`${width}px: links open a new tab, rel noopener noreferrer`, s.options.every((o) => o.target === '_blank' && /noopener/.test(o.rel) && /noreferrer/.test(o.rel)), s.options.map((o) => [o.target, o.rel]))
  ok(`${width}px: links are keyboard focusable`, s.options.every((o) => o.tab === 0), s.options.map((o) => o.tab))
  ok(`${width}px: the link sits on the checkbox's line`, s.options.every((o) => o.sameLine), s.options.map((o) => o.sameLine))
  ok(`${width}px: the question's link is clickable too`, s.legend === 'https://example.com/list', s.legend)
  if (SHOT_DIR) {
    /* the whole card, as the reader sees it */
    const el = await p.$(`.spool-main article.msg[data-msg-id="${id}"]`)
    await el.screenshot({ path: join(SHOT_DIR, `poll-option-links-${width}.png`) })
  }
  ok(`${width}px: no page error`, errors.length === 0, errors)
  await p.close()
}

async function clickLeavesUnchecked(browser) {
  const { p, errors } = await open(browser, 1440)
  const { id, form } = await seedPoll(p, POLL)
  /* control first: a click on N2's key (outside the link) checks N2 */
  await p.click(`${form} [data-testid=poll-option][data-poll-key=N2] .poll-opt__key`)
  await sleep(200)
  ok('control: a click on N2\'s key (outside the link) checks N2', await checked(p, form, 'N2'))
  const opened = new Promise((resolve) => {
    const t = setTimeout(() => resolve(null), 8000)
    browser.once('targetcreated', (tg) => { clearTimeout(t); resolve(tg) })
  })
  await p.click(`${form} [data-testid=poll-option][data-poll-key=N1] a[data-testid=poll-link]`)
  const tab = await opened
  const url = tab ? tab.url() : ''
  /* the new tab is not under test: close it, the form's page comes back */
  const popup = tab ? await tab.page().catch(() => null) : null
  if (popup) await popup.close().catch(() => {})
  await p.bringToFront()
  await sleep(SETTLE_MS)
  ok('a click on N1\'s link opens a new tab on its href', url.startsWith('https://example.com/1'), url)
  ok('the click leaves N1 unchecked', !(await checked(p, form, 'N1')))
  ok('the click posts no answer', (await answers(p, id)).length === 0)
  ok('click: no page error', errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await rendersLinks(browser, 1440)
  await rendersLinks(browser, 390)
  await clickLeavesUnchecked(browser)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
