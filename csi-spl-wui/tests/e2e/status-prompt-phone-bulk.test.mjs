// Bug SPL-7642 (owner HUM-10, 2026-12-10 "Still this bug", csitea #spool-hub-pub,
// phone, 8 topics selected, bulk AI actions -> Check report status):
// When the reader's workspace (non-t1, e.g. csitea) has no Qto doc titled
// "Status check prompt - spool-hub (generic)", Check report status must NOT
// fail with "could not be read": it falls back to the instance admin workspace's
// copy, and if that is missing too, to the built-in default text (naming doc id
// + rev, or "built-in"). A workspace's own copy still wins; two copies in one
// workspace stays refused.
//
// Red control (SPL-7642): against the pre-fix bundle (origin/master 13dd355341),
// cases A and B fail with the refusal toast and post nothing.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/status-prompt-phone-bulk.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TITLE = 'Status check prompt - spool-hub (generic)'
const OP_DOC = '5a7c0c1e-0000-4000-8000-0000000000a1'
const OWN_DOC = '5a7c0c1e-0000-4000-8000-0000000000b1'
const DUP_DOC = '5a7c0c1e-0000-4000-8000-0000000000b2'

const opFallback = {
  doc: OP_DOC,
  title: TITLE,
  rev: 22,
  text: 'Check the status from the instance admin fallback prompt.',
}

const docEntry = (id, rev, body) => ({
  id, title: TITLE, description: '', rev, root: `r-${id}`, updated: '2026-12-10T06:00:00Z',
  items: [
    { id: `r-${id}`, parent: '', ord: 1, title: '', body: '', attrs: {}, rev: 1 },
    { id: `i-${id}`, parent: `r-${id}`, ord: 1, title: 'Status', body, attrs: {}, rev: 1 },
  ],
})

const makeState = (docs) => ({
  seq: 100, placeSeq: docs.length, folders: [], docIn: [],
  place: docs.map((d, i) => ['dn-' + d.id, i + 1]),
  docs,
})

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
    } catch { /* try next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function until(p, fn, arg, ms = 8000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(50)
  }
  return false
}

const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const toastText = (p) => p.evaluate(() => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() || '')
const waitToast = (p, want, ms = 8000) => until(p, (w) => (document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() || '') === w, want, ms)
const barCount = (p) => p.evaluate(() => {
  const b = [...document.querySelectorAll('[data-test=topic-select-bar]')].find((e) => e.getClientRects().length)
  return b ? Number(b.getAttribute('data-count')) : 0
})

async function openPhoneInCsitea(browser, base, opts) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument((o) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 'csitea' }))
      if (o.docs) sessionStorage.setItem('spool.mock.doctree', JSON.stringify(o.docs))
      else sessionStorage.removeItem('spool.mock.doctree')
      if (o.op) sessionStorage.setItem('spool.mock.operator-status-prompt', JSON.stringify(o.op))
      else sessionStorage.removeItem('spool.mock.operator-status-prompt')
    } catch { /* private mode */ }
  }, opts)
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'domcontentloaded' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
  return { ctx, p, errors }
}

async function seedChannel(p, ch, count) {
  return p.evaluate(async ({ ch, count }) => {
    const app = document.querySelector('#__nuxt').__vue_app__
    const store = app.config.globalProperties.$pinia._s.get('channel')
    await store.createChannel(ch).catch(() => {})
    await app.config.globalProperties.$router.push('/channel/' + ch)
    await new Promise((r) => setTimeout(r, 500))
    const out = []
    for (let i = 1; i <= count; i++) {
      const row = await store.send(`topic ${i} in ${ch}`, undefined, undefined, undefined, 1)
      out.push({ msg_id: row.msg_id, task_id: row.task_id })
    }
    store.refresh = async () => {}
    return out
  }, { ch, count })
}

async function selectAllAndRunStatus(p, count) {
  await p.waitForSelector('[data-test=feed-header] [data-test=topic-select-listed]', { visible: true, timeout: 10000 })
  await p.click('[data-test=feed-header] [data-test=topic-select-listed]')
  const selected = await until(p, (n) => document.querySelector('[data-test=topic-select-bar]')?.getAttribute('data-count') === String(n), count, 6000)
  await p.waitForSelector('[data-test=topic-select-bar] [data-test=topic-select-act-ai]', { visible: true, timeout: 5000 })
  await p.click('[data-test=topic-select-bar] [data-test=topic-select-act-ai]')
  await p.waitForSelector('[data-testid=topic-bulk-ai-ai-status]', { visible: true, timeout: 5000 })
  await p.click('[data-testid=topic-bulk-ai-ai-status]')
  return selected
}

async function topicReplies(p, taskId, minCount = 1) {
  await p.evaluate((id) => {
    const app = document.querySelector('#__nuxt').__vue_app__
    app.config.globalProperties.$pinia._s.get('topic').openTopic(id)
  }, taskId)
  await until(p, (n) => document.querySelectorAll('.topic article.msg').length >= n, minCount, 8000)
  const texts = await p.evaluate(() => [...document.querySelectorAll('.topic article.msg')].map((e) => e.textContent || ''))
  await p.evaluate(() => {
    const app = document.querySelector('#__nuxt').__vue_app__
    app.config.globalProperties.$pinia._s.get('topic').close?.()
  })
  await until(p, () => document.querySelectorAll('.topic article.msg').length === 0, null, 4000)
  return texts
}

const srv = await startServer()
const browser = await launch()
try {
  /* A: owner's exact report - 390px phone, csitea workspace, #spool-hub-pub,
     8 topics selected, NO own doc, instance admin (operator) fallback doc present */
  {
    const { ctx, p, errors } = await openPhoneInCsitea(browser, srv.base, { op: opFallback })
    const ts = await seedChannel(p, 'spool-hub-pub', 8)
    await p.waitForSelector(card(ts[7].msg_id), { visible: true, timeout: 10000 })
    const sel = await selectAllAndRunStatus(p, 8)
    ok('A phone csitea #spool-hub-pub: selects all 8 topics', sel)
    const cleared = await until(p, () => !document.querySelector('[data-test=topic-select-bar]'), null, 12000)
    const toastOk = await waitToast(p, 'Done: 8 of 8.')
    const toast = await toastText(p)
    ok('A phone csitea (operator fallback): selection clears and snackbar reads "Done: 8 of 8."', cleared && toastOk, { cleared, toast })
    const first = await topicReplies(p, ts[0].task_id, 2)
    const last = await topicReplies(p, ts[7].task_id, 2)
    const check = (rows) => rows.some((t) => t.includes('AI action: Check report status') && t.includes('instance admin Qto doc') && t.includes(opFallback.text) && t.includes(OP_DOC) && t.includes('rev 22'))
    ok('A phone csitea: posts carry operator fallback text, doc id and rev', check(first) && check(last), { first: first.length, last: last.length })
    ok('A phone csitea: no page errors', errors.length === 0, errors)
    await ctx.close()
  }

  /* B: phone, csitea, NO own doc and NO operator doc -> built-in default fallback */
  {
    const { ctx, p, errors } = await openPhoneInCsitea(browser, srv.base, {})
    const ts = await seedChannel(p, 'spool-hub-pub', 2)
    await p.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
    await selectAllAndRunStatus(p, 2)
    const cleared = await until(p, () => !document.querySelector('[data-test=topic-select-bar]'), null, 10000)
    const toastOk = await waitToast(p, 'Done: 2 of 2.')
    const toast = await toastText(p)
    ok('B phone csitea (built-in fallback): selection clears and snackbar reads "Done: 2 of 2."', cleared && toastOk, { cleared, toast })
    const rows = await topicReplies(p, ts[0].task_id, 2)
    const hasBuiltIn = rows.some((t) => t.includes('AI action: Check report status') && /built-in/i.test(t))
    ok('B phone csitea: post names "built-in" source', hasBuiltIn, rows)
    ok('B phone csitea: no page errors', errors.length === 0, errors)
    await ctx.close()
  }

  /* C: phone, csitea WITH own doc (and operator doc also present) -> own doc wins */
  {
    const own = makeState([docEntry(OWN_DOC, 7, 'Check using csitea own prompt text.\n')])
    const { ctx, p, errors } = await openPhoneInCsitea(browser, srv.base, { docs: own, op: opFallback })
    const ts = await seedChannel(p, 'spool-hub-pub', 2)
    await p.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
    await selectAllAndRunStatus(p, 2)
    const cleared = await until(p, () => !document.querySelector('[data-test=topic-select-bar]'), null, 10000)
    const rows = await topicReplies(p, ts[0].task_id, 2)
    const hasOwn = rows.some((t) => t.includes('csitea own prompt text') && t.includes(OWN_DOC) && t.includes('rev 7'))
    ok('C phone csitea (own doc wins): posts own doc text, id and rev', cleared && hasOwn, { cleared, hasOwn })
    ok('C phone csitea: no page errors', errors.length === 0, errors)
    await ctx.close()
  }

  /* D: phone, csitea WITH two copies of the doc -> refused, nothing posted, selection kept */
  {
    const dup = makeState([docEntry(OWN_DOC, 1, 'Copy one.\n'), docEntry(DUP_DOC, 1, 'Copy two.\n')])
    const { ctx, p, errors } = await openPhoneInCsitea(browser, srv.base, { docs: dup, op: opFallback })
    const ts = await seedChannel(p, 'spool-hub-pub', 2)
    await p.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
    await selectAllAndRunStatus(p, 2)
    const refused = await until(p, () => /status check prompt could not be read/i.test(document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent || ''), null, 8000)
    const kept = (await barCount(p)) === 2
    const rows = await topicReplies(p, ts[0].task_id)
    const posted = rows.some((t) => t.includes('AI action: Check report status'))
    ok('D phone csitea (two copies): refused, selection kept, nothing posted', refused && kept && !posted, { refused, kept, posted })
    ok('D phone csitea: no page errors', errors.length === 0, errors)
    await ctx.close()
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nstatus-prompt-phone-bulk: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
