// SPL-10214 (owner HUM-10, t1 6a249c48, msg e5a70a0a): the browser tab shows
// the name of the open channel, discussion or issue, in a REAL browser on the
// mock bundle at 1440 px. The unread number in front stays (spec 079 FR-006).
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e tab-page-name
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const TOPIC = 'Review the spool WUI scaffold and keep tests green.'
const results = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(ev)}`)
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  const p = await browser.newPage()
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
    } catch { /* about:blank */ }
  })
  await setPageViewport(p, { width: 1440, height: 900 })
  /* the page's name: the title without its number and its last part, the workspace */
  const bare = (s) => s.replace(/^\(\d+\+?\) /, '').replace(/( · |^)[^·]*spool-hub$/, '')
  const titled = async (name, want) => {
    const hit = await p.waitForFunction((w) => /spool-hub$/.test(document.title) && document.title.replace(/^\(\d+\+?\) /, '').startsWith(w + ' · '), { timeout: 10000 }, want).then(() => true, (e) => {
      if (e.name !== 'TimeoutError') throw e
      return false
    })
    const title = await p.title()
    ok(name, hit, title)
    return title
  }
  const open = async (path) => {
    const res = await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    if (!res || !res.ok()) throw new Error(`${path}: HTTP ${res && res.status()}`)
  }

  await open('/channel/lobby')
  const lobby = await titled('a channel', '#lobby')
  const at = (sel) => p.waitForSelector(sel, { visible: true, timeout: NAV_TIMEOUT })
  await open(`/channel/lobby?topic=${TASK}`)
  await at('[data-test=topic-section]')
  await titled('the open discussion goes before its channel', `${TOPIC}`)
  await p.click('[data-test=topic-pane-close]')
  await titled('closed, the channel is back', '#lobby')
  await open('/channel/lobby?topic=0badc0de-0000-4000-8000-000000000000')
  await titled('a discussion that cannot be read shows the channel only', '#lobby')
  await p.click('#sidebar-panel-channels a.nav-item[data-key="alerts"]')
  await titled('leaving the page: the next channel', '#alerts')

  await open('/issues?issue=SPL-1')
  const heading = await p.waitForFunction(() => {
    const el = document.querySelector('.issues-detail__title')
    return el ? (el.value || el.querySelector('textarea, input')?.value || el.textContent || '').trim() : ''
  }, { timeout: NAV_TIMEOUT }).then((h) => h.jsonValue())
  const issue = await titled('an issue: its key and title', `SPL-1 ${heading}`)
  ok('the channel and the issue differ', bare(lobby) !== bare(issue), [lobby, issue])
  await open('/issues')
  await titled('the issue list', 'Issues')
  /* a person: the name the page itself shows */
  const shown = (sel) => p.waitForFunction((q) => document.querySelector(q)?.textContent.trim() || '', { timeout: NAV_TIMEOUT }, sel).then((h) => h.jsonValue())
  await open('/dm/HUM-2@box-wui')
  await titled('a direct message: the person', await shown('.feed-header h2'))
  await open('/people/HUM-2')
  await titled('a person', await shown('.person-card__name'))
  await open('/monitoring/agents')
  await titled('a Monitoring tab', 'Agents · Monitoring')
  await open('/reporting/releases')
  await titled('a Reporting tab', 'Releases · Reporting')
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(failed ? `FAIL: ${failed}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed ? 1 : 0)
