// Spec 186 4.10 (SPL-7208; owner HUM-10, t1 cfed7c74, msg ab9367fd: "the
// multicast text-input must have the same draft saving mechanism as in the
// omnibox"): the Multicast dialog's text is a draft of its own place,
// `mc:multicast`, kept by the Omnibox's draft code (spec 080), against the
// lde mock. Both viewports, D 1280x800 desktop and P 390x844 touch:
//   1 a draft typed in the Omnibox first (the open topic's on desktop, the
//     channel's on the phone) is the "Omnibox draft"
//   2 two topics ticked, the bar's Multicast opens the dialog; text typed in
//     it is saved after 300 ms under `mc:multicast` with "Draft saved"
//   3 the dialog closed and reopened: the text is back
//   5 a send the final check refuses: the dialog stays in compose with the
//     text, the draft is kept, and is back after a close and reopen
//   4 the page reloaded, the topics ticked again, the dialog opened: back
//     (the mock hub forgets its topics on a reload: new ones for 6)
//   6 a send every copy acks: the dialog closes, `mc:multicast` is gone, and
//     the dialog opened again is empty
//   throughout: the Omnibox draft of 1 is unchanged
//
// Red control: on the base files (MulticastDialog.vue, useComposerDraft.ts,
// drafts.ts before SPL-7208) steps 2-5 fail: nothing is stored under
// `mc:multicast` and the reopened dialog is empty.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/multicast-draft.test.mjs   # what CI does
//   node tests/e2e/multicast-draft.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const HUM = 'HUM-1'
const MC = 'mc:multicast'
const OMNIBOX = 'form.composer.omnibox--global textarea'
const FIELD = '[data-test=multicast-composer] textarea'
const MC_BTN = '[data-test=topic-select-bar] [data-test=topic-select-act-multicast]'
/* the mock hub's multicast_check hook (spool-client-mock.mjs, row M11) */
const REFUSE_KEY = 'spool.mock.multicast-refuse'
/* the composer keeps a draft 300 ms after the last key */
const SAVE_WAIT = 700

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
const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** A channel with one own topic per title, in order; their { msg_id, task_id, title }. */
const seed = (p, ch, titles) => p.evaluate(async ({ ch, titles }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const out = []
  for (const t of titles) {
    const row = await store.send(t, undefined, undefined, undefined, 1)
    out.push({ msg_id: row.msg_id, task_id: row.task_id, title: t })
  }
  store.refresh = async () => {}
  return out
}, { ch, titles })

/** The member's drafts, `{<place>: text}` */
const drafts = (p) => p.evaluate((hum) => {
  try {
    const all = JSON.parse(localStorage.getItem('spool.drafts') || '{}')[hum] || {}
    return Object.fromEntries(Object.entries(all).map(([k, v]) => [k, v.text]))
  } catch { return null }
}, HUM)
/** every draft but the dialog's: the Omnibox's */
const omniboxDrafts = async (p) => {
  const all = { ...(await drafts(p)) }
  delete all[MC]
  return JSON.stringify(all)
}

/** The selection: exactly these topics ticked (the store's add, as the card boxes do), then the bar's Multicast */
async function openDialog(p, ch, topics, touch) {
  await p.evaluate(({ ch, topics }) => {
    const sel = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topicSelect')
    sel.clear()
    sel.add(topics.map((t) => ({ task_id: t.task_id, channel: ch, title: t.title })))
  }, { ch, topics })
  await p.waitForSelector(MC_BTN, { visible: true, timeout: 5000 }).catch(() => null)
  if (touch) await p.tap(MC_BTN).catch(() => null)
  else await p.click(MC_BTN).catch(() => null)
  return until(p, () => Boolean(document.querySelector('[data-test=multicast-composer] textarea')), null, 5000)
}
/** The dialog's X (desktop) or Back (phone): closed, the selection kept */
async function closeDialog(p) {
  await p.evaluate(() => {
    const b = [...document.querySelectorAll('[data-testid=ui-dialog-close], [data-testid=ui-dialog-back]')].find((e) => e.getClientRects().length)
    b?.click()
  })
  return until(p, () => !document.querySelector('[data-test=multicast-dialog]'), null, 4000)
}
/** the dialog's state, for a failure's evidence */
const dlg = (p) => p.evaluate(() => {
  const d = document.querySelector('[data-test=multicast-dialog]')
  if (!d) return null
  const send = d.querySelector('[data-test=multicast-composer] [data-testid=send]')
  return { phase: d.getAttribute('data-phase'), canSend: d.getAttribute('data-can-send'), send: send ? send.getAttribute('aria-disabled') : null,
    targets: [...d.querySelectorAll('[data-test=multicast-target]')].map((t) => `${t.getAttribute('data-ok')}/${t.getAttribute('data-state')}`), refused: d.querySelectorAll('[data-test=multicast-refused]').length }
})
const fieldText = (p) => p.evaluate((sel) => document.querySelector(sel)?.value ?? null, FIELD)
const savedLine = (p) => p.evaluate(() => Boolean(document.querySelector('[data-test=multicast-composer] [data-testid=draft-state]')?.getClientRects().length))
const fieldIs = (p, text) => until(p, ({ sel, text }) => document.querySelector(sel)?.value === text, { sel: FIELD, text }, 4000)
const mcIs = (p, text) => until(p, ({ hum, mc, text }) => {
  try { return (JSON.parse(localStorage.getItem('spool.drafts') || '{}')[hum]?.[mc]?.text ?? '') === text } catch { return false }
}, { hum: HUM, mc: MC, text }, 4000)

async function walk(browser, base, v) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(p)
  await p.setViewport(v.viewport)
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(p)
  /* each walk starts with no drafts: the walks share the browser's storage */
  await p.evaluate(() => localStorage.removeItem('spool.drafts'))
  const ch = `s186-mcd-${v.tag}`
  let topics = await seed(p, ch, [`mcd ${v.tag} one`, `mcd ${v.tag} two`])
  await p.waitForSelector(card(topics[1].msg_id), { visible: true, timeout: 10000 })
  const L = v.label

  /* 1: the Omnibox draft (desktop: the open topic's) */
  if (v.openTopic) {
    await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), topics[0].task_id)
    await sleep(800)
  }
  await p.waitForSelector(OMNIBOX, { timeout: 5000 })
  await p.focus(OMNIBOX)
  await p.keyboard.type(`omnibox ${v.tag} draft`)
  await sleep(SAVE_WAIT)
  const omni = await omniboxDrafts(p)
  const place = v.openTopic ? `t:${topics[0].task_id}` : `ch:${ch}`
  ok(`${L}: 1 the Omnibox keeps its draft under ${v.openTopic ? 't:<open topic>' : 'ch:<channel>'}`, JSON.parse(omni)[place] === `omnibox ${v.tag} draft`, omni)

  /* 2: typed in the dialog, saved under mc:multicast with "Draft saved" */
  ok(`${L}: 2 two topics ticked, the bar's Multicast opens the dialog`, await openDialog(p, ch, topics, v.touch))
  const text = `mc draft ${v.tag} ${Date.now().toString(36)}`
  await p.focus(FIELD)
  await p.keyboard.type(text)
  ok(`${L}: 2 the dialog's text is saved under mc:multicast`, await mcIs(p, text), await drafts(p))
  ok(`${L}: 2 ... with the "Draft saved" line`, await until(p, () => Boolean(document.querySelector('[data-test=multicast-composer] [data-testid=draft-state]')?.getClientRects().length), null, 4000))
  ok(`${L}: 2 the Omnibox draft is unchanged`, (await omniboxDrafts(p)) === omni, await drafts(p))

  /* 3: closed and reopened */
  ok(`${L}: 3 the dialog closes`, await closeDialog(p))
  ok(`${L}: 3 reopened, the text is back`, await openDialog(p, ch, topics, v.touch) && await fieldIs(p, text), await fieldText(p))
  ok(`${L}: 3 ... and "Draft saved" shows`, await savedLine(p))
  ok(`${L}: 3 the Omnibox draft is unchanged`, (await omniboxDrafts(p)) === omni, await drafts(p))

  /* 5: a send the final check refuses keeps it */
  const canSend = await until(p, () => document.querySelector('[data-test=multicast-dialog]')?.getAttribute('data-can-send') === '1', null, 6000)
  await p.evaluate(({ key, title }) => localStorage.setItem(key, JSON.stringify({ [title]: 'topic_archived' })), { key: REFUSE_KEY, title: topics[1].title })
  if (v.touch) await p.tap('[data-test=multicast-composer] [data-testid=send]').catch(() => null)
  else await p.click('[data-test=multicast-composer] [data-testid=send]').catch(() => null)
  const refused = await until(p, () => document.querySelectorAll('[data-test=multicast-refused]').length === 1, null, 6000)
  ok(`${L}: 5 Send, the final check refuses one target: the dialog stays in compose`, canSend && refused && await until(p, () => document.querySelector('[data-test=multicast-dialog]')?.getAttribute('data-phase') === 'compose', null, 3000), { canSend, refused, d: await dlg(p) })
  ok(`${L}: 5 ... with the text in the box`, await fieldIs(p, text), await fieldText(p))
  await sleep(SAVE_WAIT)
  ok(`${L}: 5 ... and the draft kept`, await mcIs(p, text), await drafts(p))
  await closeDialog(p)
  ok(`${L}: 5 closed and reopened after the refusal: the text is back`, await openDialog(p, ch, topics, v.touch) && await fieldIs(p, text), await fieldText(p))
  ok(`${L}: 5 the Omnibox draft is unchanged`, (await omniboxDrafts(p)) === omni, await drafts(p))
  await p.evaluate((key) => localStorage.removeItem(key), REFUSE_KEY)

  /* 4: reload (the dialog open, its draft saved) */
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(p)
  await sleep(600)
  ok(`${L}: 4 after a reload the dialog opens with the text back`, await openDialog(p, ch, topics, v.touch) && await fieldIs(p, text), await fieldText(p))
  ok(`${L}: 4 the Omnibox draft is unchanged`, (await omniboxDrafts(p)) === omni, await drafts(p))
  /* the mock hub keeps its topics in memory: after the reload they are gone, so new ones */
  await closeDialog(p)
  topics = await seed(p, ch, [`mcd ${v.tag} three`, `mcd ${v.tag} four`])
  await p.waitForSelector(card(topics[1].msg_id), { visible: true, timeout: 10000 })

  /* 6: a send every copy acks drops it */
  await openDialog(p, ch, topics, v.touch)
  const on = await until(p, () => document.querySelector('[data-test=multicast-dialog]')?.getAttribute('data-can-send') === '1', null, 6000)
  if (v.touch) await p.tap('[data-test=multicast-composer] [data-testid=send]').catch(() => null)
  else await p.click('[data-test=multicast-composer] [data-testid=send]').catch(() => null)
  ok(`${L}: 6 Send, every copy acked: the dialog closes`, on && await until(p, () => !document.querySelector('[data-test=multicast-dialog]'), null, 8000), { on, d: await dlg(p) })
  await sleep(SAVE_WAIT)
  ok(`${L}: 6 ... and mc:multicast is gone`, (await drafts(p))?.[MC] === undefined, await drafts(p))
  ok(`${L}: 6 opened again, the dialog is empty`, await openDialog(p, ch, topics, v.touch) && await fieldIs(p, ''), await fieldText(p))
  ok(`${L}: 6 the Omnibox draft is unchanged`, (await omniboxDrafts(p)) === omni, await drafts(p))
  await closeDialog(p)
  ok(`${L}: no page errors`, errors.length === 0, errors)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await walk(browser, srv.base, { tag: 'desk', label: 'D desktop', viewport: { width: 1280, height: 800 }, touch: false, openTopic: true })
  await walk(browser, srv.base, { tag: 'phone', label: 'P 390', viewport: { width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 2 }, touch: true, openTopic: false })
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nmulticast-draft: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
