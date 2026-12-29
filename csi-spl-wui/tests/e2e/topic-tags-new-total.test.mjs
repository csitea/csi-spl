// SPL-8193 (owner HUM-10, t1 76886cfb: "the new/total should work on the
// topics view when viewed via the tags similarly to how they have been seen
// via the channels"; "the tag level should summarize the new vs the total
// msgs PER TAG and not per channel"). Real browser, mock tenant.
//
// Mock seed: billing on A (#lobby) and F (#alerts), q4-plan on A only.
// Extra lines (spool.mock.extra-messages): 4 replies in A (5 lines), 2 in F
// (3 lines). Read marks (spool.read-cursors, t:<task>.count = replies seen):
// A read at 1 reply (3 new), F read at 2 (all read, 0 new).
//
//   rows    the Tags list: billing "3/8" (A 3/5 + F 0/3, in the unread
//           badge), q4-plan "3/5": a topic with two tags counts under both,
//           a read topic adds 0 new
//   page    /tag/billing: A's card "3/5 >>" (its new on the badge), F's a
//           plain "3 >>", as a channel's cards read
//   live    one more channel line in A: billing "4/9", q4-plan "4/6"
//   RED CONTROL: drop `:unread-for="unreadOf"` from pages/tag/[slug].vue
//           -> A's card reads "5 >>" and "page" FAILS; drop the sums from
//           SidebarTopicTags.vue -> the rows read the topic counts 2 / 1
//           and "rows" FAILS.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tags-new-total.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const F = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
const TAGS = { [A]: ['billing', 'q4-plan'], [F]: ['billing'] }
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const reply = (task, channel, i) => ({
  msg_id: `8193${String(i).padStart(4, '0')}-0000-4000-8000-${task.slice(0, 12)}`, task_id: task, channel,
  from: 'CLE-07', from_box: 'box-b', to: '@channel', kind: 'note', body: `reply ${i}`,
  ts: `2026-09-18T11:0${i}:00Z`, is_parent: 0, files: [],
})
const EXTRA = [1, 2, 3, 4].map((i) => reply(A, 'lobby', i)).concat([5, 6].map((i) => reply(F, 'alerts', i)))
const MARKS = { [`t:${A}`]: { ts: '2026-09-18T11:01:30Z', id: '', count: 1 }, [`t:${F}`]: { ts: '2026-09-18T11:07:00Z', id: '', count: 2 } }

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

/* a tag row's count pill: its text, its new part and whether it wears the unread badge */
const row = (p, slug) => p.evaluate((slug) => {
  const el = document.querySelector(`#channels-subpanel-tags a.nav-item[data-tag="${slug}"] [data-testid=topic-tag-count]`)
  return el ? { text: el.querySelector('[aria-hidden=true]')?.textContent.trim() || '', badge: el.classList.contains('badge-unread'), sr: el.querySelector('.sr-only')?.textContent.trim() || '' } : null
}, slug)
/* a tag page card's replies button: "<new>/<total> >>" or "<total> >>" */
const card = (p, task) => p.evaluate((task) => {
  const art = [...document.querySelectorAll('.feed-col .live-rows [data-key]')].find((el) => el.querySelector(`[data-testid=topic-channel-pill][href*="${task}"]`))
  const btn = art?.querySelector('[data-test=topic-replies]')
  return btn ? { text: btn.textContent.replace(/\s+/g, ' ').trim(), unread: btn.querySelector('[data-test=topic-unread]')?.textContent || null } : null
}, task)
/** a live channel line, as live.onMessage hands it to the tag store */
const line = (p, m) => p.evaluate((m) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic-tags').onMessage(m), m)

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e?.message || e)))
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((tags, member, extra, marks) => {
    if (!location.protocol.startsWith('http')) return // about:blank has no storage
    localStorage.setItem('spool.mock.topic-tags', JSON.stringify(tags))
    localStorage.setItem('spool.mock.session', JSON.stringify(member))
    localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
    localStorage.setItem('spool.read-cursors', JSON.stringify(marks))
    localStorage.setItem('spool.was-signed-in', '1')
  }, TAGS, MEMBER, EXTRA, MARKS)
  const resp = await p.goto(server.base + '/tag/billing', { waitUntil: 'networkidle2', timeout: NAV })
  if (!resp?.ok()) throw new Error(`/tag/billing answered ${resp?.status()}`)
  await p.waitForSelector('.spool-shell', { timeout: STEP })

  const billing = await until(() => row(p, 'billing'), (r) => r?.text === '3/8')
  check('rows: billing sums its topics "3/8" (A 3 new of 5, F read, 3) on the unread badge', billing?.text === '3/8' && billing.badge, billing)
  check('rows: ... and names it for a screen reader', /3/.test(billing?.sr || '') && /8/.test(billing?.sr || ''), billing?.sr)
  const q4 = await until(() => row(p, 'q4-plan'), (r) => r?.text === '3/5')
  check('rows: q4-plan "3/5": A counts under both of its tags', q4?.text === '3/5' && q4.badge, q4)

  const a = await until(() => card(p, A), (c) => c?.unread === '3')
  check('page: A\'s card reads "3/5 >>", as on its channel', a?.text === '3/5 >>' && a.unread === '3', a)
  const f = await until(() => card(p, F), (c) => c?.text === '3 >>')
  check('page: F (read) reads a plain "3 >>"', f?.text === '3 >>' && f.unread === null, f)

  await line(p, { msg_id: 'live-8193-1', task_id: A, channel: 'lobby' })
  const live = await until(() => row(p, 'billing'), (r) => r?.text === '4/9')
  check('live: one more line in A -> billing "4/9"', live?.text === '4/9', live)
  check('live: ... and q4-plan "4/6"', (await until(() => row(p, 'q4-plan'), (r) => r?.text === '4/6'))?.text === '4/6', await row(p, 'q4-plan'))
  check('no page error', errors.length === 0, errors)
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-new-total-1440.png` })
  await p.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `topic-tags-new-total: ${failed} FAILED` : `topic-tags-new-total: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
