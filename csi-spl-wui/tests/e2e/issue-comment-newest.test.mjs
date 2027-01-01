// SPL-9244 (a): the issue dialog reads the NEWEST comments. It read the oldest
// 50 and no further page, so an issue with 60 comments never showed its newest
// 10. One seeded mock issue with 60 comments, at 1440 and 390 px:
//   N1 every one of the 60 is in the list, oldest first, the newest one last
//      (Message order "newest at the bottom"; part 2b orders the list by it)
//
// CONTROL: on origin/master the list holds seed-0 .. seed-49 only: N1 fails.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-comment-newest
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
/* createMockIssues: `spool.mock.issues-seed` = 1 seeds SPL-2 with this task */
const KEY = 'SPL-2'
const TASK = '00000000-0000-4000-8000-000000000002'
const N = 60
const INPUT = '[data-test=issues-comment-input]'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const T0 = Date.now() - 3600e3
const seed = Array.from({ length: N }, (_, i) => {
  const at = new Date(T0 + i * 1000).toISOString()
  return {
    v: 1, msg_id: `seed-${i}`, task_id: TASK, ts: at, received_at: at, from: 'HUM-7', from_box: 'box-wui', to: 'ALL-0', to_box: 'box-wui',
    kind: 'note', body: `seed ${i}`, files: [], channel: 'issues', parent_task_id: null, is_parent: 0,
  }
})

async function run(browser, base, width) {
  const vp = width > 820 ? { width, height: 900 } : { width, height: 844, isMobile: true, hasTouch: true }
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await setPageViewport(p, vp)
  await p.evaluateOnNewDocument((seed) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1', message_order: 'newest-last' }))
    localStorage.setItem('spool.mock.issues-seed', '1')
    localStorage.setItem('spool.mock.extra-messages', JSON.stringify(seed))
  }, seed)
  await p.goto(`${base}/issues?issue=${KEY}`, { waitUntil: 'load', timeout: NAV })
  await applyViewport(p, vp)
  await p.waitForSelector(INPUT, { timeout: NAV })
  /* the read has answered once the first seeded comment is drawn */
  await p.waitForSelector('[data-msg-id="seed-0"]', { timeout: NAV })
  const ids = await p.evaluate(() => [...document.querySelectorAll('[data-test=issues-comment]')].map((c) => c.getAttribute('data-msg-id')).filter((id) => id.startsWith('seed-')))
  const up = ids.every((id, i) => i === 0 || Number(ids[i - 1].slice(5)) < Number(id.slice(5)))
  ok(`${width} N1 all ${N} comments, oldest first, the newest last`, ids.length === N && up && ids[N - 1] === `seed-${N - 1}`, { shown: ids.length, last: ids[ids.length - 1] })
  ok(`${width} no page error`, errors.length === 0, errors)
  await ctx.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  for (const width of [1440, 390]) await run(browser, server.base, width)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
