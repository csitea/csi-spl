// SPL-10405 (owner HUM-10, t1 ca30bb92, msg ca07f86d): a poll form keeps its
// answer when the reader leaves the channel and comes back, in every workspace.
// Chrome, mock tenant, t1 and a second workspace, 1440 and 390 px: two forms are
// answered, 40 newer lines push the answers out of the feed's window (30 lines),
// then, within the minute the topic rows stay fresh: another channel and back,
// the other workspace and back (both red on master: blank), a reload (control).
// Run: BASE_URL=<generated bundle> pnpm run test:e2e poll-kept-on-return
import { loadPuppeteer } from './lib/proof.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = { waitUntil: 'networkidle2', timeout: Number(process.env.NAV_TIMEOUT ?? 60000) }
const WAIT = { timeout: 10000 }
const PATH = '/channel/alerts'
const WS = ['t1', 'ws-two']
const VIEWS = [{ width: 1440, height: 900 }, { width: 390, height: 844, isMobile: true, hasTouch: true }]
const ONE = '```poll\nWhich way?\n(A) The first way\n(B) The second way\n```'
const BOXES = '```poll\nWhich parts?\n[A] The first part\n[B] The second part\n```'

const results = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(ev ?? '')}`)
}
const store = (p, fn, ...args) => p.evaluate(`(${fn})((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get(id), ...${JSON.stringify(args)})`)
const push = (p, path) => p.evaluate((path) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(path), path)
const adopt = (p, t) => store(p, (get, t) => get('session').adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t, active_tenant: t }), t)
const sel = (id) => `.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-form]`
const answered = (p, id) => p.waitForSelector(`${sel(id)} [data-testid=poll-state][data-state=sent]`, WAIT)

async function open(p, t, forms) {
  await p.waitForSelector('.spool-main article.msg[data-msg-id]', { timeout: NAV.timeout })
  await adopt(p, t)
  for (const id of forms) await p.waitForSelector(sel(id), WAIT)
}

/* lines stored as the mock hub stores them; the open page reads them on its next feed read */
const seed = (p, rows) => p.evaluate((rows) => {
  const key = 'spool.mock.extra-messages'
  localStorage.setItem(key, JSON.stringify([...JSON.parse(localStorage.getItem(key) || '[]'), ...rows]))
}, rows)
const line = (task, body, root, s = 0) => ({ v: 1, msg_id: root || crypto.randomUUID(), task_id: task, ts: new Date(Date.now() + s * 1000).toISOString(), from: 'CLE-07', to: '@channel', kind: 'note', body, files: [], channel: 'alerts', parent_task_id: root ? null : task, is_parent: root ? 1 : 0 })

const answersInFeed = (p, forms) => store(p, (get, ids) => JSON.parse(JSON.stringify(get('channel').messages.filter((m) => ids.some((id) => String(m.body || '').includes(`Poll: ${id}`))))), forms)
const shown = (sels) => sels.map((s) => [...document.querySelectorAll(`${s} input:checked`)].map((i) => i.value).join()).join('|')

/* A on the first form, B on the second */
async function check(p, name, forms) {
  await p.waitForFunction(`(${shown})(${JSON.stringify(forms.map(sel))}) === 'A|B'`, { timeout: 3000 }).catch(() => { /* the line below says what shows */ })
  const seen = await p.evaluate(shown, forms.map(sel))
  ok(name, seen === 'A|B', { seen })
}

async function run(browser, t, vp) {
  const tag = `${t} ${vp.width}`
  const context = await browser.createBrowserContext()
  const p = await context.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport(vp)
  await p.goto(server.base + PATH, NAV)
  const [forms, tasks] = [0, 1].map(() => [crypto.randomUUID(), crypto.randomUUID()])
  await seed(p, [line(tasks[0], ONE, forms[0]), line(tasks[1], BOXES, forms[1])])
  await p.reload(NAV)
  await open(p, t, forms)
  await p.click(`${sel(forms[0])} [data-poll-key=A] input`)
  /* the sent answer may move its topic above the other: click the second form only after that */
  await answered(p, forms[0])
  await p.click(`${sel(forms[1])} [data-poll-key=B] input`)
  await p.click(`${sel(forms[1])} [data-testid=poll-send]`)
  await answered(p, forms[1])
  await check(p, `${tag}: answered`, forms)
  const sent = await answersInFeed(p, forms)
  await seed(p, Array.from({ length: 40 }, (_, i) => line(tasks[i % 2], `Later line ${i + 1}`, '', i + 1)))

  const back = async () => {
    await push(p, '/channel/public')
    await p.waitForFunction((s) => !document.querySelector(s), WAIT, sel(forms[0]))
    await push(p, PATH)
    for (const id of forms) await p.waitForSelector(sel(id), WAIT)
  }
  await back()
  await check(p, `${tag}: another channel and back`, forms)
  ok(`${tag}: the feed no longer holds the answers`, (await answersInFeed(p, forms)).length === 0)
  await adopt(p, WS.find((w) => w !== t))
  await back()
  await adopt(p, t)
  await back()
  await check(p, `${tag}: the other workspace and back`, forms)
  /* the mock hub forgets a line sent from the page on a reload; the real one stores it */
  await seed(p, sent)
  await p.reload(NAV)
  await open(p, t, forms)
  await check(p, `${tag}: a reload`, forms)
  ok(`${tag}: no page error`, errors.length === 0, errors)
  await context.close()
}

const server = await startServer()
const browser = await (await loadPuppeteer()).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const vp of VIEWS) for (const t of WS) await run(browser, t, vp).catch((e) => ok(`${t} ${vp.width}: runs to its end`, false, String(e).slice(0, 300)))
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(failed || !results.length ? `FAIL: ${failed}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed || !results.length ? 1 : 0)
