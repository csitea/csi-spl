// Spec 182 v0.19 (SPL-8580; HUM-10, t1 2ad75968 msg e7f786fc and t1 4111ef05
// msg 49e29593): large markdown prompts read as formatted docs, with a
// maximize button, in the Discussion loops and the Scheduled tasks dialogs,
// in Chrome on the mock, at 1440 x 900.
//
//   L1  add a loop with a 5-6 KB markdown prompt: the row shows its heading
//       rendered (an h1), not the plain first line
//   L2  the row's maximize button opens the whole prompt formatted, in a
//       dialog of ~90% of the screen that scrolls: every step heading is
//       there, nothing editable; Esc closes it and the loops dialog stays
//   L3  Edit: Preview flips the prompt box to the formatted prompt and back
//       to the textarea (8000 cap unchanged); the form's maximize opens the
//       doc, its X closes it
//   S1  an agent task with the same prompt: its row in Settings -> Scheduled
//       tasks shows the heading rendered; maximize opens the doc, Esc closes
//   S2  its editor fills almost the whole screen (~90% both ways); Preview
//       shows the heading; maximize opens the doc over the editor and Esc
//       closes only the doc
//
// Red control: on origin/master the row shows the prompt's first line as
// text (no h1: L1 and S1 fail) and there is no maximize button (L2, L3, S1,
// S2 fail).
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/prompt-markdown.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const CH = 'spl-8580-prompts'
const W = 1440
const H = 900

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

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

/** A prompt the size of the owner's nightly refactor prompt (5708 characters). */
function bigPrompt() {
  const parts = ['# Nightly refactor', '', 'Run every night on `master`.', '']
  let n = 0
  while (parts.join('\n').length < 5600) {
    n += 1
    parts.push(`## Step ${n}`, '', `- read the package \`pkg${n}\``, '- keep the tests green', '', '```bash', `go test ./pkg${n}/...`, '```', '')
  }
  return { text: parts.join('\n'), steps: n }
}
const PROMPT = bigPrompt()

const visible = (p, sel, timeout = 15000) => p.waitForSelector(sel, { visible: true, timeout }).then(() => true, () => false)
const gone = (p, sel, timeout = 5000) => p.waitForFunction((s) => !document.querySelector(s), { timeout }, sel).then(() => true, () => false)
const clickSel = (p, sel) => p.evaluate((s) => { const el = document.querySelector(s); if (!el || el.disabled) return false; el.click(); return true }, sel)
const count = (p, sel) => p.evaluate((s) => document.querySelectorAll(s).length, sel)
const setField = (p, sel, value) => p.evaluate((s, v) => {
  const el = document.querySelector(s)
  if (!el) return false
  el.value = v
  el.dispatchEvent(new Event(el.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true }))
  return true
}, sel, value)

/* the open maximize overlay: rendered, its box, every step heading, nothing editable, it scrolls */
const MAX = '[data-testid=prompt-max]'
async function maxState(p) {
  const up = await visible(p, `${MAX}[data-rendered=true]`, 10000)
  const s = await p.evaluate((sel) => {
    const doc = document.querySelector(sel)
    const panel = doc?.closest('[data-testid=ui-dialog]')
    const body = doc?.closest('[data-testid=ui-dialog-body]')
    const r = panel?.getBoundingClientRect()
    return doc ? {
      h1: doc.querySelector('h1')?.textContent.trim() || '',
      h2: doc.querySelectorAll('h2').length,
      last: [...doc.querySelectorAll('h2')].pop()?.textContent.trim() || '',
      code: doc.querySelectorAll('code').length,
      editable: doc.querySelectorAll('textarea, input, [contenteditable=true]').length,
      w: r ? Math.round(r.width) : 0,
      h: r ? Math.round(r.height) : 0,
      scrolls: body ? body.scrollHeight > body.clientHeight : false,
      backdrops: document.querySelectorAll('[data-testid=ui-dialog-backdrop]').length,
    } : null
  }, MAX)
  return { up, ...s }
}
const fullDoc = (s) => s.up && s.h1 === 'Nightly refactor' && s.h2 === PROMPT.steps && s.last === `Step ${PROMPT.steps}` && s.code > PROMPT.steps && s.editable === 0
const nearScreen = (s) => s.w >= W * 0.88 && s.h >= H * 0.88

async function newPage(browser) {
  const p = await browser.newPage()
  await p.setViewport({ width: W, height: H })
  p.setDefaultNavigationTimeout(NAV)
  return p
}

/** Signed in as HUM-1 on a workspace whose archive setting lets everyone set loops. */
async function signIn(p, base) {
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.evaluate(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
    localStorage.setItem('spool.mock.archive_policy', 'everyone')
    localStorage.setItem('spool.mock.role', 'developer')
  })
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV })
}

const midCard = (id) => `.spool-main article.msg[data-msg-id="${id}"]`

/** A channel with one own topic card; its msg id. */
const seedTopic = (p) => p.evaluate(async ({ CH }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const ch = app.config.globalProperties.$pinia._s.get('channel')
  await ch.createChannel(CH)
  await app.config.globalProperties.$router.push('/channel/' + CH)
  await new Promise((r) => setTimeout(r, 500))
  const one = await ch.send('SPL-8580 a topic with a long loop prompt', undefined, undefined, undefined, 1)
  return one.msg_id
}, { CH })

/** The card's ⋯ menu, then Discussion loops…; true once the dialog is up. */
async function openLoops(p, msgId) {
  for (let i = 0; i < 3; i++) {
    await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), midCard(msgId))
    await visible(p, '[data-testid=msg-menu-topic-loops]', 3000)
    await clickSel(p, '[data-testid=msg-menu-topic-loops]')
    if (await visible(p, '[data-testid=topic-loops-add]:not([disabled])', 5000)) return true
  }
  return false
}

async function loops(browser, base) {
  const p = await newPage(browser)
  await signIn(p, base)
  const card = await seedTopic(p)
  await p.waitForSelector(midCard(card), { timeout: 10000 })
  ok('L0 the loops dialog opens from the topic menu', await openLoops(p, card))

  /* L1: add the loop; its row shows the heading rendered */
  await clickSel(p, '[data-testid=topic-loops-add]')
  await visible(p, '[data-testid=topic-loops-prompt]')
  await clickSel(p, '[data-testid=topic-loops-trigger-before_agent_reply]')
  await setField(p, '[data-testid=topic-loops-prompt]', PROMPT.text)
  await clickSel(p, '[data-testid=topic-loops-save]')
  const row = '[data-testid=topic-loops-row-prompt]'
  const rendered = await visible(p, `${row}[data-rendered=true] h1`, 10000)
  const r = await p.evaluate((s) => {
    const el = document.querySelector(s)
    return el ? { h1: el.querySelector('h1')?.textContent.trim() || '', h2: el.querySelectorAll('h2').length, clamped: el.scrollHeight > el.clientHeight } : null
  }, row)
  ok(`L1 a ${PROMPT.text.length}-character markdown prompt: the row shows its heading rendered, all of it inside a scrolling box`,
    rendered && r?.h1 === 'Nightly refactor' && r.h2 === PROMPT.steps && r.clamped, r)

  /* L2: maximize from the row */
  ok('L2 the row has a labelled maximize button', await p.evaluate(() => {
    const b = document.querySelector('[data-testid=topic-loops-row-prompt-maximize]')
    return Boolean(b && b.getAttribute('aria-label') === 'Maximize prompt' && b.title === 'Maximize prompt')
  }))
  await clickSel(p, '[data-testid=topic-loops-row-prompt-maximize]')
  const m = await maxState(p)
  ok('L2 maximize opens the whole prompt formatted, read-only, ~90% of the screen, scrolling', fullDoc(m) && nearScreen(m) && m.scrolls && m.backdrops === 2, m)
  await p.keyboard.press('Escape')
  const closed = await gone(p, MAX)
  ok('L2 Esc closes the doc and the loops dialog stays', closed && await count(p, '[data-testid=topic-loops-list]') === 1)

  /* L3: Edit -> Preview -> back; the form's maximize, closed by its X */
  await clickSel(p, '[data-testid=topic-loops-edit]')
  await visible(p, '[data-testid=topic-loops-prompt]')
  const cap = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-prompt]')?.maxLength)
  /* the stored prompt is trimmed: the text before the flip is the one to see after it */
  const before = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-prompt]')?.value || '')
  await clickSel(p, '[data-testid=topic-loops-prompt-preview]')
  const pv = await visible(p, '[data-testid=topic-loops-form-prompt-view][data-rendered=true] h1', 10000)
  const noArea = await count(p, '[data-testid=topic-loops-prompt]') === 0
  await clickSel(p, '[data-testid=topic-loops-prompt-preview]')
  const back = before === PROMPT.text.trim() && await p.evaluate((want) => document.querySelector('[data-testid=topic-loops-prompt]')?.value === want, before)
  ok('L3 Preview shows the prompt formatted in the form, Edit brings the textarea back with the text, 8000 cap', pv && noArea && back && cap === 8000, { pv, noArea, back, cap })
  await clickSel(p, '[data-testid=topic-loops-form-prompt-maximize]')
  const fm = await maxState(p)
  ok('L3 the form\'s maximize opens the whole prompt formatted', fullDoc(fm) && nearScreen(fm), fm)
  await p.evaluate((sel) => [...(document.querySelector(sel)?.closest('[data-testid=ui-dialog]')?.querySelectorAll('[data-testid=ui-dialog-close]') || [])].find((b) => b.offsetParent)?.click(), MAX)
  ok('L3 its X closes the doc and the form stays', await gone(p, MAX) && await count(p, '[data-testid=topic-loops-form]') === 1)
  await p.close()
}

const SETTINGS = '[data-test=tenant-settings-scheduled-tasks]'
const TASK = 'Nightly refactor task'

async function tasks(browser, base) {
  const p = await newPage(browser)
  await p.goto(`${base}/`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('[data-test=top-bar]', { timeout: NAV })
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    .adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
  /* before the first task read: the mock reads spool.mock.tasks once */
  await p.evaluate((name, prompt) => localStorage.setItem('spool.mock.tasks', JSON.stringify([{
    task_id: '00000000-0000-4000-8000-000000008580', name, scope_object: 'topic', scope_where: ['alerts'], scope_query: '', trigger_kind: 'daily',
    trigger_spec: { at: '08:00' }, tz: 'UTC', action_kind: 'agent', action_spec: { prompt }, max_objects: 100, owner_id: 'HUM-1',
  }])), TASK, PROMPT.text)
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/tenant-settings/scheduled-tasks'))

  /* S1: the row shows the heading rendered; maximize opens the doc */
  const row = `${SETTINGS} [data-test=sched-tasks-row] [data-testid=sched-tasks-prompt]`
  const rendered = await visible(p, `${row}[data-rendered=true] h1`, 30000)
  const h1 = await p.evaluate((s) => document.querySelector(`${s} h1`)?.textContent.trim() || '', row)
  ok('S1 the agent task\'s row shows its prompt formatted (the heading rendered)', rendered && h1 === 'Nightly refactor', h1)
  await clickSel(p, `${SETTINGS} [data-testid=sched-tasks-prompt-maximize]`)
  const m = await maxState(p)
  ok('S1 maximize opens the whole prompt formatted, ~90% of the screen, scrolling', fullDoc(m) && nearScreen(m) && m.scrolls, m)
  await p.keyboard.press('Escape')
  ok('S1 Esc closes the doc', await gone(p, MAX))

  /* S2: the editor fills almost the whole screen; Preview; maximize over the editor */
  await p.evaluate((r, n) => [...document.querySelectorAll(`${r} [data-test=sched-tasks-row]`)]
    .find((x) => x.querySelector('[data-test=sched-tasks-name]')?.textContent.trim() === n)?.querySelector('[data-test=sched-tasks-edit]')?.click(), SETTINGS, TASK)
  const up = await visible(p, '[data-test=sched-editor-prompt]', 10000)
  const box = await p.evaluate(() => {
    const r = document.querySelector('[data-test=sched-editor]')?.closest('[data-testid=ui-dialog]')?.getBoundingClientRect()
    const ta = document.querySelector('[data-test=sched-editor-prompt]')?.getBoundingClientRect()
    return r ? { w: Math.round(r.width), h: Math.round(r.height), prompt: ta ? Math.round(ta.height) : 0 } : null
  })
  ok('S2 the editor fills almost the whole screen and its prompt box is tall', up && box && nearScreen(box) && box.prompt >= H * 0.3, box)
  await clickSel(p, '[data-test=sched-editor-prompt-preview]')
  const pv = await visible(p, '[data-testid=sched-editor-prompt-view][data-rendered=true] h1', 10000)
  await clickSel(p, '[data-test=sched-editor-prompt-preview]')
  const back = await p.evaluate((want) => document.querySelector('[data-test=sched-editor-prompt]')?.value === want, PROMPT.text)
  ok('S2 Preview shows the prompt formatted in the editor, Edit brings the textarea back with the text', pv && back, { pv, back })
  await clickSel(p, '[data-testid=sched-editor-prompt-maximize]')
  const em = await maxState(p)
  ok('S2 the editor\'s maximize opens the whole prompt formatted over it', fullDoc(em) && nearScreen(em), em)
  await p.keyboard.press('Escape')
  ok('S2 Esc closes only the doc; the editor stays', await gone(p, MAX) && await count(p, '[data-test=sched-editor]') === 1)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
const errors = []
try {
  for (const [name, run] of [['loops', loops], ['tasks', tasks]]) {
    try {
      await run(browser, srv.base)
    } catch (e) {
      ok(`${name}: ran to the end`, false, String(e).slice(0, 300))
    }
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exit(failed.length || !results.length || errors.length ? 1 : 0)
