// Spec 196 3.3 (SPL-8048; owner HUM-10, t1 86e4ef5b, msg 58f18889: "the
// selection and execution of multicast and all of the other currently
// supported actions in a tag listing of topics should work exactly the same
// [way as it is] working in single [channel] topic listing"): the selection
// bar on /tag/<slug>, against the lde mock (no hub). Every case ticks 2
// topics of 2 channels that carry one tag.
//
//   S  desktop 1280: the cards' boxes tick both topics; the bar reads
//      "2 selected in 2 channels" and offers the channel list's actions in
//      its order; Esc clears; the header's tick selects the 2 listed, the
//      bar's page box none
//   M  Multicast opens with both topics, sends, and both hold the text
//   C  Copy links puts both /t/<task_id> links on the clipboard
//   I  AI actions -> Check report status posts in both topics
//   F  Free up resources and Close lanes finish for both; Close and Discard
//      confirm with the count, and both cards leave the list at once
//   A  Archive: both cards leave the list at once
//   D  Delete asks first; Cancel keeps both; confirmed, both cards leave
//   Z  SPL-8280 (owner csitea 410b14d2, msg 998212aa): Pause, after Archive,
//      pauses both: "Paused: 2 of 2", both cards show the Paused badge;
//      ticked again the button reads Resume and resumes both; with one of
//      the two paused it reads Pause, pauses the other and counts the
//      paused one as skipped
//   P  a phone (390): the header's tick puts the bar in row 2, the tag
//      title stays, the first card does not move, no sideways scroll;
//      Multicast opens with both
//
// The cards must leave with no hub frame: the mock sends none, and live the
// list must not wait for one.
//
// Red control (SPL-8048, mock bundle, n=1, 2026-12-15): FeedHeader.vue and
// useTopicBulkActions.ts as before the fix 6/41, with it 43/43.
//
// Red control (SPL-10048): `.msg { content-visibility: hidden }` on the
// phone's tag page until the tick or 1.5 s (a card not drawn yet); without the
// wait for the drawn cards P fails with the CI's own numbers, {"before":383,"after":513}.
//
// Run:
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tag-bulk.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH_A = 's196-bulk-a'
const CH_B = 's196-bulk-b'
const ACTS = ['read', 'multicast', 'archive', 'pause', 'copy-link', 'delete', 'ai', 'free']
const BAR = '[data-test=topic-select-bar]'
/* the mock doctree's saved state: the status check prompt doc (as topic-select-bulk.test.mjs) */
const STATUS_DOC = '5a7c0c1e-0000-4000-8000-000000000002'
const STATUS_TEXT = 'What is the status of this topic?'
const STATUS_DOC_STATE = {
  seq: 100, placeSeq: 1, folders: [], docIn: [], place: [['dn-' + STATUS_DOC, 1]],
  docs: [{
    id: STATUS_DOC, title: 'Status check prompt - spool-hub (generic)', description: '', rev: 3, root: 'r0', updated: '2026-12-02T16:00:00Z',
    items: [
      { id: 'r0', parent: '', ord: 1, title: '', body: '', attrs: {}, rev: 1 },
      { id: 'i1', parent: 'r0', ord: 1, title: 'Status', body: STATUS_TEXT + '\n', attrs: {}, rev: 1 },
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

/** fn(arg) in the page until it is truthy, or `ms` runs out: false, which the check then reports. */
async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg)) return true
    await sleep(100)
  }
  return false
}

const card = (t) => `.spool-main article.msg[data-msg-id="${t.msg_id}"]`
const act = (id) => `${BAR} [data-test=topic-select-act-${id}]`
/** A click on the visible `sel`; false (not a throw) when there is none, so the red run reports every case. */
async function click(p, sel, ms = 4000) {
  const there = await until(p, (sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length && !e.disabled), sel, ms)
  if (there) await p.click(sel)
  return there
}
/** The visible selection bar: its counts, its action ids in order, its result line. */
const bar = (p) => p.evaluate((BAR) => {
  const b = [...document.querySelectorAll(BAR)].find((e) => e.getClientRects().length)
  if (!b) return null
  return {
    count: Number(b.getAttribute('data-count')),
    channels: Number(b.getAttribute('data-channels')),
    text: b.querySelector('[data-test=topic-select-count]')?.textContent?.trim() || '',
    acts: [...b.querySelectorAll('[data-test^=topic-select-act-]')].map((e) => e.getAttribute('data-test').replace('topic-select-act-', '')),
    result: b.querySelector('[data-test=topic-select-result]')?.textContent?.replace(/\s+/g, ' ').trim() || '',
  }
}, BAR)
const barGone = (p, ms = 8000) => until(p, (BAR) => !document.querySelector(BAR), BAR, ms)
const toastIs = (p, text) => until(p, (text) => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() === text, text, 6000)
const toast = (p) => p.evaluate(() => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() || '')
const push = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
const onScreen = (p, t) => p.evaluate((sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), card(t))
/** Neither card is in the list any more. */
const left = (p, ts) => until(p, (sels) => sels.every((s) => ![...document.querySelectorAll(s)].some((e) => e.getClientRects().length)), ts.map(card), 4000)

/** One topic in each of the 2 channels, both carrying `tag`; then /tag/<tag> with both cards listed. */
async function seedTag(p, tag) {
  const ts = await p.evaluate(async ({ tag, chs }) => {
    const g = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
    const store = g.$pinia._s.get('channel')
    const out = []
    for (const ch of chs) {
      if (!store.channels.some((c) => (c.id || c.name || c) === ch)) await store.createChannel(ch).catch(() => {})
      await g.$router.push('/channel/' + ch)
      await new Promise((r) => setTimeout(r, 400))
      const row = await store.send(`${tag} in ${ch}`, undefined, undefined, undefined, 1)
      await g.$pinia._s.get('topic-tags').addTag(row.task_id, tag)
      out.push({ ch, msg_id: row.msg_id, task_id: row.task_id })
    }
    return out
  }, { tag, chs: [CH_A, CH_B] })
  await push(p, '/tag/' + tag)
  for (const t of ts) await p.waitForSelector(card(t), { visible: true, timeout: 10000 })
  return ts
}
/** seedTag, then the header's tick: both topics of the tag listing selected. */
async function seedTicked(p, tag) {
  const ts = await seedTag(p, tag)
  const hit = await click(p, '[data-test=feed-header] [data-test=topic-select-listed]')
  const both = hit && await until(p, (BAR) => document.querySelector(BAR)?.getAttribute('data-count') === '2', BAR, 4000)
  ok(`${tag}: the header's tick selects the 2 topics listed`, both, await bar(p))
  return ts
}
/** Does topic `t` hold a post with `text`? Read in the open topic's pane, from its own channel. */
async function topicHas(p, t, text) {
  await push(p, '/channel/' + t.ch)
  await p.waitForSelector(card(t), { visible: true, timeout: 10000 })
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), t.task_id)
  const got = await until(p, (text) => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length && e.textContent.includes(text)), text, 8000)
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').close?.())
  return got
}

async function selecting(p) {
  const ts = await seedTag(p, 'tb-select')
  for (const t of ts) {
    await p.hover(card(t))
    await click(p, `${card(t)} [data-test=topic-select-hit]`)
  }
  ok('S: a tick on both cards shows the bar: 2 topics in 2 channels', await until(p, (BAR) => document.querySelector(BAR)?.getAttribute('data-channels') === '2', BAR, 4000), await bar(p))
  const b = await bar(p)
  ok('S: it reads "2 selected in 2 channels"', b?.text === '2 selected in 2 channels', b)
  ok('S: it offers the channel list\'s actions, in its order', JSON.stringify(b?.acts) === JSON.stringify(ACTS), b)
  await p.keyboard.press('Escape')
  const cleared = await until(p, () => document.querySelectorAll('.spool-main .msg--ticked').length === 0, null, 4000)
  ok('S: Esc clears the selection, the header is back', cleared && await p.evaluate(() => Boolean(document.querySelector('[data-test=feed-header]'))))
  ok('S: the header\'s tick selects both', await click(p, '[data-test=feed-header] [data-test=topic-select-listed]') && await until(p, (BAR) => document.querySelector(BAR)?.getAttribute('data-count') === '2', BAR, 4000), await bar(p))
  ok('S: the bar\'s page box unticks both', await click(p, `${BAR} [data-test=topic-select-page]`) && await barGone(p, 4000), await bar(p))
}

const dialogTargets = (p) => p.evaluate(() => [...document.querySelectorAll('[data-test=multicast-target]')].map((t) => t.getAttribute('data-task')).sort())
const isBoth = (got, ts) => JSON.stringify(got) === JSON.stringify(ts.map((t) => t.task_id).sort())

async function multicast(p) {
  const ts = await seedTicked(p, 'tb-multicast')
  await click(p, act('multicast'))
  const ready = await until(p, () => document.querySelector('[data-test=multicast-dialog]')?.getAttribute('data-can-send') === '1', null, 6000)
  const got = await dialogTargets(p)
  ok('M: Multicast opens with both topics, and Send is allowed', ready && isBoth(got, ts), got)
  if (!ready) return
  const text = 'tag listing multicast text'
  await p.focus('[data-test=multicast-composer] textarea')
  await p.keyboard.type(text)
  await until(p, () => document.querySelector('[data-test=multicast-composer] [data-testid=send]')?.getAttribute('aria-disabled') === 'false', null, 4000)
  await click(p, '[data-test=multicast-composer] [data-testid=send]')
  ok('M: every copy sent: the dialog closes and the selection empties', await until(p, () => !document.querySelector('[data-test=multicast-dialog]'), null, 8000) && await barGone(p, 4000), await bar(p))
  const seen = [await topicHas(p, ts[0], text), await topicHas(p, ts[1], text)]
  ok('M: both topics hold the text', seen.every(Boolean), seen)
}

async function copyLinks(p, base) {
  const ts = await seedTicked(p, 'tb-copy')
  await click(p, act('copy-link'))
  ok('C: the selection empties and the snackbar reads "Copied 2 links"', await barGone(p) && await toastIs(p, 'Copied 2 links'), await toast(p))
  const clip = (await p.evaluate(() => navigator.clipboard.readText())).split('\n').sort()
  ok('C: the clipboard holds both topic links', JSON.stringify(clip) === JSON.stringify(ts.map((t) => `${base}/t/${t.task_id}`).sort()), clip)
}

async function aiActions(p) {
  const ts = await seedTicked(p, 'tb-ai')
  await click(p, act('ai'))
  await click(p, '[data-testid=topic-bulk-ai-ai-status]')
  ok('I: Check report status finishes for both', await barGone(p) && await toastIs(p, 'Done: 2 of 2.'), { bar: await bar(p), toast: await toast(p) })
  const seen = [await topicHas(p, ts[0], STATUS_TEXT), await topicHas(p, ts[1], STATUS_TEXT)]
  ok('I: both topics hold the status check post', seen.every(Boolean), seen)
}

async function freeUp(p) {
  for (const [pick, said] of [['topic-free', 'Resources freed: 2 of 2'], ['topic-close-lanes', 'Lanes closed: 2 of 2']]) {
    const ts = await seedTicked(p, `tb-${pick}`)
    await click(p, act('free'))
    await click(p, `[data-testid=topic-bulk-free-${pick}]`)
    ok(`F: ${pick} says "${said}"`, await barGone(p) && await toastIs(p, said), { bar: await bar(p), toast: await toast(p) })
    ok(`F: ${pick} keeps both cards`, await onScreen(p, ts[0]) && await onScreen(p, ts[1]))
  }
  for (const [pick, confirm, said] of [['topic-close', 'Close 2', 'Closed: 2 of 2'], ['topic-discard', 'Discard 2', 'Discarded: 2 of 2']]) {
    const ts = await seedTicked(p, `tb-${pick}`)
    await click(p, act('free'))
    await click(p, `[data-testid=topic-bulk-free-${pick}]`)
    const asked = await until(p, (want) => document.querySelector('[data-testid=topic-close-confirm-confirm]')?.textContent?.trim() === want, confirm, 6000)
    await click(p, '[data-testid=topic-close-confirm-confirm]')
    ok(`F: ${pick} confirms "${confirm}", then says "${said}"`, asked && await barGone(p) && await toastIs(p, said), { asked, bar: await bar(p), toast: await toast(p) })
    ok(`F: ${pick}: both cards leave the tag listing`, await left(p, ts))
  }
}

async function archive(p) {
  const ts = await seedTicked(p, 'tb-archive')
  await click(p, act('archive'))
  ok('A: Archive says "Archived: 2 of 2"', await barGone(p) && await toastIs(p, 'Archived: 2 of 2'), { bar: await bar(p), toast: await toast(p) })
  ok('A: both cards leave the tag listing', await left(p, ts))
}

const badged = (p, t) => p.evaluate((sel) => [...document.querySelectorAll(`${sel} [data-testid=paused-badge]`)].some((e) => e.getClientRects().length), card(t))
const badges = (p, ts, on) => until(p, ({ sels, on }) => sels.every((s) => [...document.querySelectorAll(`${s} [data-testid=paused-badge]`)].some((e) => e.getClientRects().length) === on), { sels: ts.map(card), on }, 6000)
const pauseLabel = (p) => p.evaluate((sel) => document.querySelector(sel)?.getAttribute('aria-label') || '', act('pause'))
const tickAll = async (p) => await click(p, '[data-test=feed-header] [data-test=topic-select-listed]') && await until(p, (BAR) => document.querySelector(BAR)?.getAttribute('data-count') === '2', BAR, 4000)

async function pause(p) {
  const ts = await seedTicked(p, 'tb-pause')
  ok('Z: the button reads Pause while the topics are live', await pauseLabel(p) === 'Pause', await pauseLabel(p))
  await click(p, act('pause'))
  ok('Z: Pause says "Paused: 2 of 2"', await barGone(p) && await toastIs(p, 'Paused: 2 of 2'), { bar: await bar(p), toast: await toast(p) })
  ok('Z: both cards show the Paused badge', await badges(p, ts, true), [await badged(p, ts[0]), await badged(p, ts[1])])
  ok('Z: ticked again, the button reads Resume', await tickAll(p) && await until(p, (sel) => document.querySelector(sel)?.getAttribute('aria-label') === 'Resume', act('pause'), 4000), await pauseLabel(p))
  await click(p, act('pause'))
  ok('Z: Resume says "Resumed: 2 of 2", both badges go', await barGone(p) && await toastIs(p, 'Resumed: 2 of 2') && await badges(p, ts, false), { toast: await toast(p), b: [await badged(p, ts[0]), await badged(p, ts[1])] })
  await p.hover(card(ts[0]))
  await click(p, `${card(ts[0])} [data-test=topic-select-hit]`)
  await click(p, act('pause'))
  ok('Z: one topic ticked and paused: "Paused: 1 of 1"', await barGone(p) && await toastIs(p, 'Paused: 1 of 1') && await badges(p, [ts[0]], true), await toast(p))
  ok('Z: one of two paused, the button reads Pause', await tickAll(p) && await pauseLabel(p) === 'Pause', await pauseLabel(p))
  await click(p, act('pause'))
  ok('Z: it pauses the other and counts the paused one skipped', await barGone(p) && await toastIs(p, 'Paused: 1 of 2 (1 skipped)') && await badges(p, ts, true), await toast(p))
}

async function remove(p) {
  const ts = await seedTicked(p, 'tb-delete')
  await click(p, act('delete'))
  ok('D: Delete asks first: "Delete the selected topics (2)?"', await until(p, () => [...document.querySelectorAll('[role=dialog]')].some((e) => e.textContent.includes('Delete the selected topics (2)?')), null, 4000))
  await click(p, '[data-testid=topic-bulk-delete-cancel]')
  await until(p, () => !document.querySelector('[data-testid=topic-bulk-delete-confirm]'), null, 3000)
  ok('D: Cancel keeps the cards and the selection', (await bar(p))?.count === 2 && await onScreen(p, ts[0]) && await onScreen(p, ts[1]), await bar(p))
  await click(p, act('delete'))
  await click(p, '[data-testid=topic-bulk-delete-confirm]')
  ok('D: Delete says "Deleted: 2 of 2"', await barGone(p) && await toastIs(p, 'Deleted: 2 of 2'), { bar: await bar(p), toast: await toast(p) })
  ok('D: both cards leave the tag listing', await left(p, ts))
}

async function open(browser, base, viewport) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((state) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
      if (!sessionStorage.getItem('spool.mock.doctree')) sessionStorage.setItem('spool.mock.doctree', JSON.stringify(state))
    } catch { /* no storage: the checks fail */ }
  }, STATUS_DOC_STATE)
  await p.setViewport(viewport)
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  /* the first cards bring the topic-tags store */
  const up = await until(p, () => {
    const s = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s
    return Boolean(s?.get('channel') && s.get('topic-tags'))
  }, null, NAV_TIMEOUT)
  if (!up) throw new Error('the app did not start')
  return { p, errors }
}

async function desktop(browser, base) {
  await browser.defaultBrowserContext().overridePermissions(base, ['clipboard-read', 'clipboard-write', 'clipboard-sanitized-write'])
  const { p, errors } = await open(browser, base, { width: 1280, height: 800 })
  await selecting(p)
  await multicast(p)
  await copyLinks(p, base)
  await aiActions(p)
  await freeUp(p)
  await archive(p)
  await pause(p)
  await remove(p)
  ok('desktop: no page errors', errors.length === 0, errors)
  await p.close()
}

async function phone(browser, base) {
  const { p, errors } = await open(browser, base, { width: 390, height: 844, isMobile: true, hasTouch: true })
  const ts = await seedTag(p, 'tb-phone')
  /* SPL-10048: a card not drawn yet measures its size estimate (MessageCard.vue content-visibility,
     88 px for 218), so the card under it stood 130 px too high; no reader sees that size */
  const drawn = (sels) => sels.every((s) => document.querySelector(`${s} [data-testid=card-body]`)?.checkVisibility({ contentVisibilityAuto: true }))
  ok('P: both cards are drawn', await until(p, drawn, ts.map(card)))
  const top = () => p.evaluate((sel) => Math.round(document.querySelector(sel).getBoundingClientRect().top), card(ts[0]))
  const before = await top()
  await click(p, '[data-test=feed-header] [data-test=topic-select-listed]')
  ok('P: the header\'s tick selects both', await until(p, (BAR) => document.querySelector(BAR)?.getAttribute('data-count') === '2', BAR, 4000), await bar(p))
  ok('P: the bar is the header\'s second row; the tag title stays', await p.evaluate((BAR) => Boolean(document.querySelector(`[data-test=feed-header] ${BAR}`)) && document.querySelector('[data-test=feed-header] h2')?.textContent.trim() === '#tb-phone', BAR))
  ok('P: the cards do not move', Math.abs((await top()) - before) <= 1, { before, after: await top() })
  ok('P: no sideways scroll', await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth))
  ok('P: Pause is in the bar (SPL-8280)', await p.evaluate((sel) => Boolean(document.querySelector(sel)), act('pause')))
  await click(p, act('multicast'))
  await until(p, () => document.querySelectorAll('[data-test=multicast-target]').length === 2, null, 6000)
  const got = await dialogTargets(p)
  ok('P: Multicast opens with both topics', isBoth(got, ts), got)
  ok('phone: no page errors', errors.length === 0, errors)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await desktop(browser, srv.base)
  await phone(browser, srv.base)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-tag-bulk: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
