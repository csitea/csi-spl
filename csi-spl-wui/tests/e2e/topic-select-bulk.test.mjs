// Spec 186 section 7.1.8 (SPL-6983; owner HUM-10, t1 7058517f, msgs
// 0783271e, db6305d6 and 918addfb): the selection bar's Archive, Copy link
// and Delete, against the lde mock (no hub), 1280x800 desktop.
//   B  the bar's actions read Mark as read, Multicast, Archive, Pause, Copy link, Delete, AI actions, Free up
//      (spec 186 7.1.9, SPL-7064), in that order
//   C  Copy link on 2 topics puts their 2 /t/<task_id> links on the clipboard,
//      one per line; the selection empties and the snackbar reads "Copied 2 links"
//   A  Archive on 3 topics, one of them archived from its own card menu first:
//      the other 2 leave the list; the refused one stays ticked ("1 selected")
//      and the result line reads "Done: 2 of 3" and names it
//   D  Delete asks first: "Delete the selected topics (3)?"; Cancel keeps the
//      3 topics and the selection; Delete removes all 3, the selection empties
//      and the snackbar reads "Deleted: 3 of 3"
//   I  AI actions opens the menu of the card menu's actions but Turn into an
//      issue (SPL-8212), Check report
//      status among them and no Analyse (HUM-10 274e8b18, msgs 3edb96f3,
//      4fe9c3fe); Check report status on 2 topics posts "AI action: Check
//      report status" with the text of the workspace's status check Qto doc
//      (seeded in the tab's mock doctree) in each topic, the selection
//      empties and the snackbar reads "Done: 2 of 2."
//
// Red control (SPL-6983): the file fails with the bar's useTopicBulkActions()
// call removed (B, C, A, D and I find no button).
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/topic-select-bulk.test.mjs   # what CI does
//   node tests/e2e/topic-select-bulk.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH_COPY = 's186-bulk-copy'
const CH_ARCH = 's186-bulk-archive'
const CH_DEL = 's186-bulk-delete'
const CH_AI = 's186-bulk-ai'
/* the mock doctree's saved state (-doctree-mock.ts restore): one doc titled as
   the status check prompt (msg-ai-actions.mjs STATUS_PROMPT_DOC_TITLE) */
const STATUS_DOC = '5a7c0c1e-0000-4000-8000-000000000002'
const STATUS_DOC_STATE = {
  seq: 100, placeSeq: 1, folders: [], docIn: [], place: [['dn-' + STATUS_DOC, 1]],
  docs: [{
    id: STATUS_DOC, title: 'Status check prompt - spool-hub (generic)', description: '', rev: 3, root: 'r0', updated: '2026-12-02T16:00:00Z',
    items: [
      { id: 'r0', parent: '', ord: 1, title: '', body: '', attrs: {}, rev: 1 },
      { id: 'i1', parent: 'r0', ord: 1, title: 'Status', body: 'What is the status of this topic?\n', attrs: {}, rev: 1 },
    ],
  }],
}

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
const mounted = (p) => until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
/** The visible selection bar: its count, its action ids in order, its result line. */
const bar = (p) => p.evaluate(() => {
  const b = [...document.querySelectorAll('[data-test=topic-select-bar]')].find((e) => e.getClientRects().length)
  if (!b) return null
  return {
    count: Number(b.getAttribute('data-count')),
    acts: [...b.querySelectorAll('[data-test^=topic-select-act-]')].map((e) => e.getAttribute('data-test').replace('topic-select-act-', '')),
    result: b.querySelector('[data-test=topic-select-result]')?.textContent?.replace(/\s+/g, ' ').trim() || '',
  }
})
const toast = (p) => p.evaluate(() => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() || '')
const listed = (p, id) => p.evaluate((sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), card(id))

/** A channel with one own topic per title, in order; their { msg_id, task_id }. */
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

const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** The header's tick: every topic the (fresh) channel lists, `n` of them. */
async function tickAll(p, n) {
  await p.click('[data-test=feed-header] [data-test=topic-select-listed]')
  return until(p, (n) => document.querySelector('[data-test=topic-select-bar]')?.getAttribute('data-count') === String(n), n, 4000)
}
const act = (p, id) => p.click(`[data-test=topic-select-bar] [data-test=topic-select-act-${id}]`)

async function copyLinks(d, base) {
  const ts = await seed(d, CH_COPY, ['bulk copy one', 'bulk copy two'])
  await d.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
  ok('B: the header tick selects the 2 topics', await tickAll(d, 2), await bar(d))
  const b = await bar(d)
  ok('B: the bar reads Mark as read, Multicast, Archive, Pause, Copy link, Delete, AI actions, Free up', JSON.stringify(b?.acts) === JSON.stringify(['read', 'multicast', 'archive', 'pause', 'copy-link', 'delete', 'ai', 'free']), b)
  await act(d, 'copy-link').catch(() => {})
  ok('C: Copy link empties the selection (no bar)', await until(d, () => !document.querySelector('[data-test=topic-select-bar]'), null, 4000), await bar(d))
  const clip = await d.evaluate(() => navigator.clipboard.readText()).catch((e) => `ERR ${e}`)
  /* the links follow the selection's order (the list's reading order), so compare the set */
  const want = ts.map((t) => `${base}/t/${t.task_id}`).sort()
  const got = String(clip).split('\n')
  ok('C: the clipboard holds the 2 topic links, one per line', got.length === 2 && JSON.stringify([...got].sort()) === JSON.stringify(want), { clip, want })
  ok('C: the snackbar reads "Copied 2 links"', await until(d, () => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() === 'Copied 2 links', null, 3000), await toast(d))
}

async function archive(d) {
  const ts = await seed(d, CH_ARCH, ['bulk archive one', 'bulk archive two', 'bulk archive gone'])
  await d.waitForSelector(card(ts[2].msg_id), { visible: true, timeout: 10000 })
  ok('A: the header tick selects the 3 topics', await tickAll(d, 3), await bar(d))
  /* "bulk archive gone" is archived from its own card menu: the bulk call is then refused for it */
  /* the menu of exactly that card: a contextmenu on its own element (a mouse click at a point can land on its neighbour under the bar) */
  await d.evaluate((sel) => {
    const el = document.querySelector(sel)
    if (!el) return
    el.scrollIntoView({ block: 'center' })
    const r = el.getBoundingClientRect()
    el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 2, clientX: r.left + 40, clientY: r.top + 12 }))
  }, card(ts[2].msg_id))
  await d.waitForSelector('[data-testid=msg-menu-archive]', { visible: true, timeout: 4000 }).catch(() => {})
  await d.click('[data-testid=msg-menu-archive]').catch(() => {})
  const gone = await until(d, (sel) => !document.querySelector(sel), card(ts[2].msg_id), 4000)
  ok('A: its card menu archived "bulk archive gone"; the selection still holds 3', gone && (await bar(d))?.count === 3, await bar(d))
  await act(d, 'archive').catch(() => {})
  const settled = await until(d, () => Boolean(document.querySelector('[data-test=topic-select-result]')), null, 6000)
  const b = await bar(d)
  ok('A: the refused topic stays ticked: "1 selected"', settled && b?.count === 1, b)
  ok('A: the result line reads "Done: 2 of 3" and names "bulk archive gone"', /Done: 2 of 3/.test(b?.result || '') && /bulk archive gone/.test(b?.result || ''), b)
  const left = await until(d, (sels) => sels.every((sel) => ![...document.querySelectorAll(sel)].some((e) => e.getClientRects().length)), [card(ts[0].msg_id), card(ts[1].msg_id)], 4000)
  ok('A: the 2 archived topics left the list', left, { one: await listed(d, ts[0].msg_id), two: await listed(d, ts[1].msg_id) })
  await d.click('[data-test=topic-select-clear]')
}

async function remove(d) {
  const ts = await seed(d, CH_DEL, ['bulk delete one', 'bulk delete two', 'bulk delete three'])
  await d.waitForSelector(card(ts[2].msg_id), { visible: true, timeout: 10000 })
  ok('D: the header tick selects the 3 topics', await tickAll(d, 3), await bar(d))
  await act(d, 'delete').catch(() => {})
  const asked = await until(d, () => [...document.querySelectorAll('[role=dialog]')].some((e) => e.textContent.includes('Delete the selected topics (3)?')), null, 4000)
  ok('D: Delete asks first: "Delete the selected topics (3)?"', asked)
  await d.click('[data-testid=topic-bulk-delete-cancel]').catch(() => {})
  await until(d, () => !document.querySelector('[data-testid=topic-bulk-delete-confirm]'), null, 3000)
  ok('D: Cancel keeps the 3 topics and the selection', (await bar(d))?.count === 3 && (await listed(d, ts[0].msg_id)) && (await listed(d, ts[2].msg_id)), await bar(d))
  await act(d, 'delete').catch(() => {})
  await d.waitForSelector('[data-testid=topic-bulk-delete-confirm]', { visible: true, timeout: 4000 }).catch(() => {})
  await d.click('[data-testid=topic-bulk-delete-confirm]').catch(() => {})
  ok('D: Delete empties the selection (no bar)', await until(d, () => !document.querySelector('[data-test=topic-select-bar]'), null, 6000), await bar(d))
  ok('D: the 3 topics left the list', ts.every(Boolean) && !(await listed(d, ts[0].msg_id)) && !(await listed(d, ts[1].msg_id)) && !(await listed(d, ts[2].msg_id)))
  ok('D: the snackbar reads "Deleted: 3 of 3"', await until(d, () => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() === 'Deleted: 3 of 3', null, 3000), await toast(d))
}

/** Does topic `taskId` hold a post with `text`? Read from the topic store's open pane. */
async function topicHas(p, ch, t, text) {
  await p.evaluate((ch) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/channel/' + ch), ch)
  await p.waitForSelector(card(t.msg_id), { visible: true, timeout: 10000 }).catch(() => {})
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), t.task_id)
  const got = await until(p, (text) => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length && e.textContent.includes(text)), text, 8000)
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').close?.())
  await sleep(200)
  return got
}

async function aiActions(d) {
  /* before the page's first doctree read: the mock restores this state on it */
  await d.evaluate((state) => { try { sessionStorage.setItem('spool.mock.doctree', JSON.stringify(state)) } catch { /* */ } }, STATUS_DOC_STATE)
  const ts = await seed(d, CH_AI, ['bulk ai one', 'bulk ai two'])
  await d.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
  ok('I: the header tick selects the 2 topics', await tickAll(d, 2), await bar(d))
  await act(d, 'ai').catch(() => {})
  const menu = await until(d, () => document.querySelectorAll('[data-testid^=topic-bulk-ai-ai-]').length === 7
    && !document.querySelector('[data-testid=topic-bulk-ai-ai-issue]'), null, 4000)
  ok('I: AI actions opens the menu of the seven (SPL-8900: Re-incarnate discussion; SPL-8212: no Turn into an issue)', menu, await d.evaluate(() => [...document.querySelectorAll('[data-testid^=topic-bulk-ai-]')].map((e) => e.getAttribute('data-testid'))))
  const ids = await d.evaluate(() => [...document.querySelectorAll('[data-testid^=topic-bulk-ai-ai-]')].map((e) => e.getAttribute('data-testid')))
  ok('I: the menu has Check report status and no Analyse', ids.includes('topic-bulk-ai-ai-status') && !ids.includes('topic-bulk-ai-ai-analyse'), ids)
  await d.click('[data-testid=topic-bulk-ai-ai-status]').catch(() => {})
  ok('I: Check report status empties the selection (no bar)', await until(d, () => !document.querySelector('[data-test=topic-select-bar]'), null, 8000), await bar(d))
  ok('I: the snackbar reads "Done: 2 of 2."', await until(d, () => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() === 'Done: 2 of 2.', null, 3000), await toast(d))
  const seen = [await topicHas(d, CH_AI, ts[0], 'What is the status of this topic?'), await topicHas(d, CH_AI, ts[1], 'What is the status of this topic?')]
  ok('I: each topic holds the "AI action: Check report status" post with the doc\'s text', seen.every(Boolean), seen)
}

async function desktop(browser, base) {
  await browser.defaultBrowserContext().overridePermissions(base, ['clipboard-read', 'clipboard-write', 'clipboard-sanitized-write'])
  const d = await browser.newPage()
  const errors = []
  d.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  d.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(d)
  await d.setViewport({ width: 1280, height: 800 })
  await d.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await d.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(d)
  await copyLinks(d, base)
  await archive(d)
  await remove(d)
  await aiActions(d)
  ok('no page errors', errors.length === 0, errors)
  await d.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await desktop(browser, srv.base)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-select-bulk: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
