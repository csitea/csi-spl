// SPL-9430 (owner HUM-10, t1 3d115ea5, msg 98f26e83: "the check box is
// missing for the issues channel, it should be possible to also run the
// multiple actions set on the issues discussions the same way as they can be
// run on the regular discussions"): the selection bar in #issues, against the
// lde mock (7 seeded issues, SPL-2..SPL-8), at 1280x800 and at 360x780 touch,
// each in its own browser context:
//   T  two #issues cards are ticked (desktop: their boxes; phone: the card
//      menu's "Select", then a box); the bar offers Archive, Mark as read,
//      Copy link, Delete and AI actions, the actions that run on an issue's
//      discussion
//   A  Archive on the two archives their issues: both cards leave #issues,
//      the snackbar reads "Archived: 2 of 2"
//   D  Delete on two asks first, saying that 2 issues are deleted too;
//      Delete removes both, the snackbar reads "Deleted: 2 of 2"
//   I  AI actions on one: its menu has no Re-incarnate (a new topic, refused
//      in #issues); Find risks posts in the issue's discussion, "Done: 1 of 1."
//   M  a mixed selection (two topics of an ordinary channel and one #issues
//      card): the bar offers Multicast, whose dialog lists only the two
//      ordinary topics; Esc keeps all 3 ticked
//   R  one ordinary topic is archived from its own card menu first; Archive
//      on the 3 then archives the other topic and the issue ("Done: 2 of 3",
//      one result line for both kinds) and the refused topic stays ticked
//
// CONTROL: on origin/master an #issues card has no box and no "Select", so
// T, A, D, I, M and R fail.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/topic-select-issues.test.mjs   # what CI does
//   node tests/e2e/topic-select-issues.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
/* a mock issue's task id is 00000000-0000-4000-8000-<n, 12 digits> (issues-channel.test.mjs) */
const T = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const CH_MIX = 's9430-mixed'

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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** fn(arg) in the page until it is truthy, or `ms` runs out. */
async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(100)
  }
  return false
}

const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const shown = (p, sel) => p.evaluate((sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), sel)
const bar = (p) => p.evaluate(() => {
  const b = [...document.querySelectorAll('[data-test=topic-select-bar]')].find((e) => e.getClientRects().length)
  if (!b) return null
  return {
    count: Number(b.getAttribute('data-count')),
    acts: [...b.querySelectorAll('[data-test^=topic-select-act-]')].map((e) => e.getAttribute('data-test').replace('topic-select-act-', '')),
    result: b.querySelector('[data-test=topic-select-result]')?.textContent?.replace(/\s+/g, ' ').trim() || '',
  }
})
const toastIs = (p, text) => until(p, (text) => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() === text, text, 4000)
const act = (p, id) => p.click(`[data-test=topic-select-bar] [data-test=topic-select-act-${id}]`)
const go = (p, path) => p.evaluate((path) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(path), path)
const gone = (p, ids) => until(p, (sels) => sels.every((sel) => ![...document.querySelectorAll(sel)].some((e) => e.getClientRects().length)), ids.map(card), 6000)

/** A channel with one own topic per title; their { msg_id, task_id }. */
const seed = (p, ch, titles) => p.evaluate(async ({ ch, titles }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const out = []
  for (const t of titles) {
    const row = await store.send(t, undefined, undefined, undefined, 1)
    out.push({ msg_id: row.msg_id, task_id: row.task_id })
  }
  store.refresh = async () => {}
  return out
}, { ch, titles })

/** The card's menu, opened on its own element (a click at a point can land on a neighbour). */
async function openMenu(p, id) {
  await p.evaluate((sel) => {
    const el = document.querySelector(sel)
    if (!el) return
    el.scrollIntoView({ block: 'center' })
    el.querySelector('[data-testid=msg-menu-btn]')?.click()
  }, card(id))
}

/** Ticks card `id`: the box (desktop, or a phone already selecting), else the phone card menu's "Select". */
async function tick(p, id, phone) {
  await p.waitForSelector(card(id), { visible: true, timeout: 10000 }).catch(() => {})
  const selecting = await p.evaluate(() => Boolean(document.querySelector('[data-test=topic-select-bar]')))
  if (phone && !selecting) {
    await openMenu(p, id)
    await p.waitForSelector('[data-testid=msg-menu-topic-select]', { visible: true, timeout: 4000 }).catch(() => {})
    await p.click('[data-testid=msg-menu-topic-select]').catch(() => {})
  } else {
    await p.evaluate((sel) => {
      const el = document.querySelector(sel)
      el?.scrollIntoView({ block: 'center' })
      el?.querySelector('[data-test=topic-select-box]')?.click()
    }, card(id))
  }
  return until(p, (sel) => document.querySelector(sel)?.classList.contains('msg--ticked'), card(id), 4000)
}

async function issuesTickArchive(p, w, phone) {
  await go(p, '/channel/issues')
  await p.waitForSelector(card(T(3)), { visible: true, timeout: NAV_TIMEOUT }).catch(() => {})
  const t = (await tick(p, T(2), phone)) && (await tick(p, T(3), phone))
  ok(`T ${w}: two #issues cards are ticked`, t && (await bar(p))?.count === 2, await bar(p))
  const b = await bar(p)
  ok(`T ${w}: the bar offers Archive, Mark as read, Copy link, Delete, AI actions (no Multicast, Pause, Free up)`, JSON.stringify(b?.acts) === JSON.stringify(['archive', 'read', 'copy-link', 'delete', 'ai']), b)
  await act(p, 'archive').catch(() => {})
  ok(`A ${w}: the snackbar reads "Archived: 2 of 2"`, await toastIs(p, 'Archived: 2 of 2'), await bar(p))
  ok(`A ${w}: both cards left #issues and the selection is empty`, (await gone(p, [T(2), T(3)])) && !(await bar(p)))
}

async function issuesDelete(p, w, phone) {
  const t = (await tick(p, T(4), phone)) && (await tick(p, T(5), phone))
  ok(`D ${w}: two more #issues cards are ticked`, t && (await bar(p))?.count === 2, await bar(p))
  await act(p, 'delete').catch(() => {})
  const asked = await until(p, () => [...document.querySelectorAll('[role=dialog]')].some((e) => e.textContent.includes('Delete the selected topics (2)?')), null, 4000)
  const line = await p.evaluate(() => document.querySelector('[data-testid=topic-bulk-delete-issues]')?.textContent?.trim() || '')
  ok(`D ${w}: Delete asks first and says that 2 issues are deleted too`, asked && /^2 of them are issue discussions: those issues and their sub-issues are deleted too\.$/.test(line), line)
  await p.click('[data-testid=topic-bulk-delete-confirm]').catch(() => {})
  ok(`D ${w}: the snackbar reads "Deleted: 2 of 2"`, await toastIs(p, 'Deleted: 2 of 2'), await bar(p))
  ok(`D ${w}: both cards left #issues`, await gone(p, [T(4), T(5)]))
  /* the calls ran on the ISSUES: the Issues list no longer lists SPL-2..5 (archived, deleted), SPL-6 and SPL-7 stay */
  await go(p, '/issues')
  const listed = (k) => `[data-test=issues-row][data-key="${k}"], [data-test=issues-card][data-key="${k}"]`
  const keys = await until(p, (sels) => sels.keep.some((s) => document.querySelector(s)), { keep: [listed('SPL-6'), listed('SPL-7')] }, 10000)
    && await p.evaluate((sels) => sels.every((s) => !document.querySelector(s)), ['SPL-2', 'SPL-3', 'SPL-4', 'SPL-5'].map(listed))
  ok(`A+D ${w}: the Issues list no longer lists the 4 archived and deleted issues`, keys, await p.evaluate(() => [...document.querySelectorAll('[data-key]')].map((e) => e.getAttribute('data-key'))))
  await go(p, '/channel/issues')
}

async function aiActions(p, w, phone) {
  const t = await tick(p, T(8), phone)
  ok(`I ${w}: one more #issues card is ticked`, t && (await bar(p))?.count === 1, await bar(p))
  await act(p, 'ai').catch(() => {})
  await until(p, () => document.querySelectorAll('[data-testid^=topic-bulk-ai-ai-]').length > 0, null, 4000)
  const ids = await p.evaluate(() => [...document.querySelectorAll('[data-testid^=topic-bulk-ai-ai-]')].map((e) => e.getAttribute('data-testid')))
  ok(`I ${w}: the AI menu has Find risks and no Re-incarnate`, ids.includes('topic-bulk-ai-ai-risks') && !ids.includes('topic-bulk-ai-ai-reincarnate'), ids)
  await p.click('[data-testid=topic-bulk-ai-ai-risks]').catch(() => {})
  ok(`I ${w}: the snackbar reads "Done: 1 of 1."`, await toastIs(p, 'Done: 1 of 1.'), await bar(p))
  const posted = await until(p, (task) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').messages
    .some((m) => (m.task_id === task || m.parent_task_id === task) && String(m.body || '').includes('ai-action=risks')), T(8), 6000)
  ok(`I ${w}: Find risks posted in the issue's discussion`, posted)
}

async function mixed(p, w, phone) {
  const ts = await seed(p, CH_MIX + (phone ? '-p' : '-d'), [`mixed one ${w}`, `mixed two ${w}`])
  const t = (await tick(p, ts[0].msg_id, phone)) && (await tick(p, ts[1].msg_id, phone))
  await go(p, '/channel/issues')
  const t2 = await tick(p, T(6), phone)
  const b = await bar(p)
  ok(`M ${w}: a mixed selection of 3 offers Multicast`, t && t2 && b?.count === 3 && b.acts.includes('multicast'), b)
  await act(p, 'multicast').catch(() => {})
  await until(p, () => Boolean(document.querySelector('[data-test=multicast-dialog]')), null, 4000)
  const lines = await p.evaluate(() => [...document.querySelectorAll('[data-test=multicast-target]')].map((e) => e.getAttribute('data-task')))
  ok(`M ${w}: the Multicast dialog lists only the two ordinary topics`, JSON.stringify([...lines].sort()) === JSON.stringify(ts.map((x) => x.task_id).sort()), lines)
  await p.keyboard.press('Escape')
  await until(p, () => !document.querySelector('[data-test=multicast-dialog]'), null, 4000)
  ok(`M ${w}: Esc closes it and all 3 stay ticked`, (await bar(p))?.count === 3, await bar(p))

  /* R: "mixed two" archived from its own card menu: the bulk call is then refused for it */
  await go(p, '/channel/' + CH_MIX + (phone ? '-p' : '-d'))
  await p.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 }).catch(() => {})
  await openMenu(p, ts[1].msg_id)
  await p.waitForSelector('[data-testid=msg-menu-archive]', { visible: true, timeout: 4000 }).catch(() => {})
  await p.click('[data-testid=msg-menu-archive]').catch(() => {})
  ok(`R ${w}: its card menu archived "mixed two"; 3 still ticked`, (await gone(p, [ts[1].msg_id])) && (await bar(p))?.count === 3, await bar(p))
  await act(p, 'archive').catch(() => {})
  await until(p, () => Boolean(document.querySelector('[data-test=topic-select-result]')), null, 6000)
  const r = await bar(p)
  ok(`R ${w}: one result line counts both kinds, "Done: 2 of 3", naming "mixed two"`, /Done: 2 of 3/.test(r?.result || '') && r.result.includes(`mixed two ${w}`), r)
  ok(`R ${w}: the refused topic stays ticked: 1 selected`, r?.count === 1, r)
  ok(`R ${w}: "mixed one" left its channel`, await gone(p, [ts[0].msg_id]))
  await go(p, '/channel/issues')
  /* the feed has drawn (SPL-7, never ticked, is there) before the absence is read */
  const drawn = await p.waitForSelector(card(T(7)), { visible: true, timeout: 10000 }).then(() => true, () => false)
  ok(`R ${w}: the issue's card left #issues`, drawn && await gone(p, [T(6)]))
  await p.click('[data-test=topic-select-clear]').catch(() => {})
}

async function run(browser, base, w, phone) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.issues-seed', '7')
    } catch { /* private mode */ }
  })
  await p.setViewport(phone ? { width: w, height: 780, isMobile: true, hasTouch: true, deviceScaleFactor: 2 } : { width: w, height: 800 })
  await p.goto(`${base}/channel/issues`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
  await issuesTickArchive(p, w, phone)
  await issuesDelete(p, w, phone)
  await aiActions(p, w, phone)
  await mixed(p, w, phone)
  ok(`${w}: no page errors`, errors.length === 0, errors)
  await ctx.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await run(browser, srv.base, 1280, false)
  await run(browser, srv.base, 360, true)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-select-issues: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
