// Spec 187 row S8b (SPL-7668): the Instance view's usage table (6.2, the
// SPL-7560 read GET /v1/operator/task-usage), proved in a REAL browser
// against the mock bundle. As a t1 admin (the mock hook
// spool.mock.instance-admin) Settings -> Scheduled tasks shows the instance
// tasks' row and the workspace's row, each count next to its cap; a cap
// lowered and saved reads the usage again and marks the cell "at the cap";
// a failed read shows its plain line, never a blank table.
//
// Plant the defect and watch it go red (the read fails from the start, so
// step 2 finds no rows):
//   PROVE_RED=fail node tests/e2e/scheduled-tasks-usage.test.mjs
//
//   BASE_URL=<generated mock bundle> node tests/e2e/scheduled-tasks-usage.test.mjs
// SHOT=<file.png> saves a screenshot of the table.
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

const TASK = { task_id: '11111111-1111-4111-8111-111111111111', name: 'Nudge', owner_id: 'HUM-1', scope_object: 'topic', scope_where: ['general'], scope_query: '', trigger_kind: 'daily', trigger_spec: { at: '08:00' }, action_kind: 'archive', action_spec: {} }

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  defaultViewport: { width: 1400, height: 900 },
  args: CHROME_LAUNCH_ARGS,
})
const rows = (p) => p.$$eval('[data-test=sched-usage-row]', (els) => els.map((e) => ({
  tenant: e.getAttribute('data-tenant'),
  head: e.querySelector('th')?.textContent.trim().replace(/\s+/g, ' '),
  tasks: e.querySelector('[data-test=sched-usage-tasks]')?.textContent.trim().replace(/\s+/g, ' '),
  runs: e.querySelector('[data-test=sched-usage-runs]')?.textContent.trim().replace(/\s+/g, ' '),
  tokens: e.querySelector('[data-test=sched-usage-tokens]')?.textContent.trim().replace(/\s+/g, ' '),
})))

async function open(p, hooks) {
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate((h) => {
    localStorage.clear()
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
    for (const [k, v] of Object.entries(h)) localStorage.setItem(k, JSON.stringify(v))
  }, hooks)
  await p.goto(server.base + '/tenant-settings/scheduled-tasks', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  // Only a t1 admin gets the usage table; for any other admin wait for the
  // workspace's own task list and the instance read's settle instead, so the
  // step 6 control never sits out two NAV_TIMEOUTs on a table that is absent.
  if (hooks['spool.mock.instance-admin'] !== true) {
    await p.waitForSelector('[data-test=sched-tasks]', { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
    await p.waitForNetworkIdle({ idleTime: 300, timeout: NAV_TIMEOUT }).catch(() => null)
    return
  }
  await p.waitForSelector('[data-test=sched-usage]', { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  await p.waitForFunction(() => document.querySelector('[data-test=sched-usage]')?.getAttribute('aria-busy') === 'false', { timeout: NAV_TIMEOUT }).catch(() => null)
}

try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await open(p, { 'spool.mock.instance-admin': true, 'spool.mock.tasks': [TASK], ...(RED === 'fail' ? { 'spool.mock.task-usage-fail': true } : {}) })

  ok('1 a t1 admin sees the usage table in the Instance section', Boolean(await p.$('[data-test=sched-instance] [data-test=sched-usage]')))
  let got = await rows(p)
  ok('2 the instance tasks\' row first, then the workspace\'s', got.map((r) => r.tenant).join() === ',mock' && /^Instance tasks/.test(got[0]?.head || ''), got)
  const ws = got[1] || {}
  ok('3 each count sits next to its cap', ws.tasks === '1 of 100' && ws.runs === '0 of 50' && ws.tokens === '0 of 500,000', ws)
  if (process.env.SHOT) await (await p.$('[data-test=sched-usage]'))?.screenshot({ path: process.env.SHOT })

  await p.click('[data-test=sched-instance-override-add]')
  const inputs = await p.$$('[data-test=sched-instance-overrides] .sched-inst__override input')
  await inputs[0].type('mock')
  await inputs[1].type('0')
  await p.click('[data-test=sched-instance-save]')
  await p.waitForFunction(() => /at the cap/.test(document.querySelector('[data-tenant=mock] [data-test=sched-usage-runs]')?.textContent || ''), { timeout: NAV_TIMEOUT }).catch(() => null)
  got = await rows(p)
  const why = await p.evaluate(() => ({
    error: document.querySelector('[data-test=sched-instance-error]')?.textContent || '',
    inputs: [...document.querySelectorAll('[data-test=sched-instance-overrides] .sched-inst__override input')].map((i) => i.value),
  }))
  ok('4 a lowered cap, saved, reads the usage again and marks the cell at the cap', got[1]?.runs === '0 of 0 at the cap', { row: got[1], ...why })

  const q = await browser.newPage()
  await open(q, { 'spool.mock.instance-admin': true, 'spool.mock.task-usage-fail': true })
  const line = await q.$eval('[data-test=sched-usage-failed]', (e) => e.textContent.trim()).catch(() => '')
  ok('5 a failed read shows its plain line, no table', line === 'The usage could not be read. Reload the page to try again.' && (await rows(q)).length === 0, line)

  const r = await browser.newPage()
  await open(r, {})
  ok('6 CONTROL: an admin outside t1 sees the workspace\'s tasks, no Instance section and no usage', Boolean(await r.$('[data-test=sched-tasks]')) && !(await r.$('[data-test=sched-instance]')) && !(await r.$('[data-test=sched-usage]')))
  ok('7 no page error', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((x) => !x.ok).length
console.log(`scheduled-tasks-usage: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
