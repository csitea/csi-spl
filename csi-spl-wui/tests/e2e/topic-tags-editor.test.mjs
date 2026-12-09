// Spec 196 row T6 (SPL-7138): the open topic's tag bar and the card menu's
// "Edit tags". Owner answers: any member who can see the topic adds and
// removes its tags (poll e659ae15 A); an existing or near-duplicate tag is
// offered first and "Create" is explicit (bdbd5ee3 #2 A); a tag reads #name
// (#4 B); "Edit tags" is in the phone card menu too (df5386bf B, #3 B).
//
// Mock: HUM-1 is a developer (no admin role); the #alerts topic ffff... is
// GRK-03's, so HUM-1 is NOT its author. Seed (spool.mock.topic-tags):
// billing on ffff, bug and café on bbbb (#lobby).
//
// Checks, at 1440 px and 390 px (a phone):
//   chips     the card and the header read #billing, named "Tag billing"
//   member    the non-author developer sees + Add tag and each chip's x
//             (red control: gate the bar on the author -> FAILS)
//   near      typing bugs with bug in use: bug is the top row and Enter
//             picks it; "Create tag #bugs" then makes the new one
//             (red control: Enter creates the typed slug -> FAILS)
//   fold      cafe finds café
//   keys      Escape closes the editor, focus back on + Add tag; Backspace
//             in the empty input goes to the last chip's x, a second one
//             removes it; a bad tag says why
//   remove    a chip's x removes the tag
//   live      the Tags list counts and /tag/bug follow the writes; a
//             topic_tags frame from another tab shows in the open bar
//   menu      the card menu's Edit tags opens the topic and focuses the input,
//             on the desktop and in the phone sheet; on the lobby task it is
//             listed DISABLED with the place reason (one shape)
//   phone     44 px chip, x and + Add tag (its ::before tap box); a 1rem (>= 16 px) input
//   demo      a demo visitor (spool.mock.me demo_user, SPL-7359, spec 196 3.2):
//             the card menu has no Edit tags, at 1440 and in the 390 sheet,
//             where Open keeps its slot (red control: topicMenuLocks locks
//             tags for a demo visitor -> listed disabled, Open gone -> FAILS)
//
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tags-editor.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' // the lobby task (mock-ids.ts)
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const F = 'ffffffff-ffff-4fff-8fff-ffffffffffff' // #alerts, by GRK-03
const F_MSG = '66666666-6666-4666-8666-666666666666'
const TAGS = { [F]: ['billing'], [B]: ['bug', 'café'] }
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

const ADD = 'aside[data-pane=topic] [data-testid=topic-tag-add-btn]'
const BAR = 'aside[data-pane=topic] [data-testid=topic-tags-bar]'
const path = (p) => p.evaluate(() => decodeURIComponent(location.pathname))
const push = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
const store = (p, fn, arg) => p.evaluate((fn, arg) => {
  const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic-tags')
  return new Function('s', 'arg', `return (${fn})(s, arg)`)(s, arg)
}, String(fn), arg)
const chips = (p) => p.$$eval(`${BAR} [data-testid=topic-tag-chip]`, (els) => els.map((el) => el.dataset.tag))
const options = (p) => p.$$eval(`${BAR} [data-testid=topic-tag-option]`, (els) => els.map((el) => el.dataset.tag))
const focused = (p) => p.evaluate(() => document.activeElement?.getAttribute('data-testid') || '')
const note = (p) => p.$eval(`${BAR} [data-testid=topic-tag-note]`, (el) => el.textContent.trim()).catch(() => '')
const box = (p, sel) => p.$eval(sel, (el) => { const r = el.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)] }).catch(() => [0, 0])
/* a click on the shown one of `sel` */
const tap = (p, sel) => p.evaluate((q) => {
  const el = [...document.querySelectorAll(q)].find((x) => x.getBoundingClientRect().width > 0)
  if (!el) return false
  el.click()
  return true
}, sel)

async function open(browser, width, height, to, me = null) {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((tags, member, me) => {
    try {
      localStorage.setItem('spool.mock.topic-tags', JSON.stringify(tags))
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.mock.role', 'developer')
      localStorage.setItem('spool.mock.archive_policy', 'everyone')
      localStorage.setItem('spool.was-signed-in', '1')
      if (me) localStorage.setItem('spool.mock.me', JSON.stringify(me))
    } catch { /* no storage: the checks fail */ }
  }, TAGS, MEMBER, me)
  await p.goto(server.base + to, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: STEP }).catch(() => null)
  return p
}

/** The topic ffff... open in the right pane, its +T toggle button shown on row 2. */
async function openTopic(p) {
  await push(p, `/channel/alerts?topic=${F}`)
  return Boolean(await p.waitForSelector(ADD, { visible: true, timeout: STEP }).catch(() => null))
}

async function chipsAndMember(p, w) {
  check(`${w}: the topic opens with its +T button on row 2`, await openTopic(p))
  const card = await until(() => p.$eval(`.spool-main article.msg[data-msg-id="${F_MSG}"] [data-testid=topic-tag-chip]`, (el) => [el.textContent.trim(), el.getAttribute('aria-label')]).catch(() => []), (v) => v.length)
  check(`${w}: the card chip reads #billing, named "Tag billing"`, card[0] === '#billing' && card[1] === 'Tag billing', card)
  const hiddenByDefault = !(await p.$(BAR)) && (await p.$eval(ADD, (el) => el.getAttribute('aria-expanded')).catch(() => '')) === 'false'
  check(`${w}: tags are hidden by default until +T is clicked (SPL-7386)`, hiddenByDefault)
  await tap(p, ADD)
  await p.waitForSelector(BAR, { visible: true, timeout: STEP }).catch(() => null)
  const head = await p.$eval(`${BAR} [data-testid=topic-tag-chip] a`, (el) => [el.textContent.trim(), el.getAttribute('aria-label')]).catch(() => [])
  check(`${w}: clicking +T reveals the header chip #billing, named "Tag billing"`, head[0] === '#billing' && head[1] === 'Tag billing', head)
  check(`${w}: a non-author developer sees +T open (aria-expanded=true) and each chip's x`, (await p.$eval(ADD, (el) => el.getAttribute('aria-expanded'))) === 'true' && (await p.$$(`${BAR} [data-testid=topic-tag-remove]`)).length === 1)
  /* SPL-7386: clicking +T with empty input hides tags again */
  await tap(p, ADD)
  check(`${w}: clicking +T with empty input hides tags again`, (await until(() => p.$(BAR).then((el) => !el), Boolean)) && (await p.$eval(ADD, (el) => el.getAttribute('aria-expanded'))) === 'false')
}

async function nearAndCreate(p, w) {
  await tap(p, ADD)
  check(`${w}: +T opens the tags bar and focuses the combobox`, (await until(() => focused(p), (f) => f === 'topic-tag-input')) === 'topic-tag-input')
  /* SPL-7386: typing text and clicking +T saves that tag and keeps tags shown */
  await p.keyboard.type('plus-save')
  await tap(p, ADD)
  const plusSaved = await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => t.includes('plus-save'))
  check(`${w}: clicking +T with text in the input saves the tag and keeps tags shown`, plusSaved.includes('plus-save') && Boolean(await p.$(BAR)), plusSaved)
  await p.click(`${BAR} [data-testid=topic-tag-chip][data-tag=plus-save] [data-testid=topic-tag-remove]`)
  await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => !t.includes('plus-save'))
  await p.focus(`${BAR} [data-testid=topic-tag-input]`)
  await p.keyboard.type('cafe')
  check(`${w}: cafe finds café (folded)`, (await until(() => options(p), (o) => o.includes('café'))).includes('café'), await options(p))
  await p.keyboard.press('Escape')
  check(`${w}: Escape closes it, focus back on + Add tag`, (await until(() => focused(p), (f) => f === 'topic-tag-add-btn')) === 'topic-tag-add-btn' && !(await p.$(`${BAR} [data-testid=topic-tag-input]`)))
  await tap(p, ADD)
  await until(() => focused(p), (f) => f === 'topic-tag-input')
  await p.keyboard.type('bugs')
  const top = await until(() => options(p), (o) => o.length > 0)
  const create = await p.$eval(`${BAR} [data-testid=topic-tag-create]`, (el) => el.textContent.trim()).catch(() => '')
  check(`${w}: bugs with bug in use: bug is the top row, "Create tag #bugs" is explicit`, top[0] === 'bug' && create === 'Create tag #bugs', [top, create])
  await p.keyboard.press('Enter')
  const after = await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => t.includes('bug') || t.includes('bugs'))
  check(`${w}: Enter picks the existing bug, not a new bugs`, after.includes('bug') && !after.includes('bugs'), after)
  await p.keyboard.type('bugs')
  await p.waitForSelector(`${BAR} [data-testid=topic-tag-create]`, { timeout: STEP }).catch(() => null)
  await p.click(`${BAR} [data-testid=topic-tag-create]`)
  const made = await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => t.includes('bugs'))
  check(`${w}: the Create row makes bugs`, made.join() === 'billing,bug,bugs', made)
  check(`${w}: the header shows the three chips`, (await until(() => chips(p), (c) => c.length === 3)).join() === 'billing,bug,bugs', await chips(p))
}

async function keysAndRemove(p, w) {
  await p.keyboard.type('!!')
  await p.keyboard.press('Enter')
  check(`${w}: a bad tag says why (role=status)`, (await until(() => note(p), (n) => n.length > 0)).startsWith('Not a tag'), await note(p))
  await p.keyboard.press('Backspace')
  const back = await until(() => p.evaluate(() => document.activeElement?.closest('[data-testid=topic-tag-chip]')?.dataset.tag || ''), (t) => t === 'bugs')
  check(`${w}: Backspace in the empty input goes to the last chip's x`, back === 'bugs', back)
  await p.keyboard.press('Backspace')
  const kb = await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => !t.includes('bugs'))
  check(`${w}: a second Backspace removes that tag`, kb.join() === 'billing,bug', kb)
  await p.click(`${BAR} [data-testid=topic-tag-chip][data-tag=billing] [data-testid=topic-tag-remove]`)
  const left = await until(() => store(p, (s, id) => [...(s.tagsByTask[id] || [])], F), (t) => !t.includes('billing'))
  check(`${w}: a chip's x removes the tag`, left.join() === 'bug', left)
}

async function live(p, w) {
  const counts = await store(p, (s) => s.tags.map((t) => `${t.slug}:${t.count}`))
  check(`${w}: the tag list follows the writes (bug 2; bugs and billing gone at 0)`, counts.join() === 'bug:2,café:1', counts)
  await store(p, (s, id) => s.onFrame({ type: 'topic_tags', task_id: id, tags: ['bug', 'ops'], added: 'ops' }), F)
  check(`${w}: a topic_tags frame from another tab shows in the open bar`, (await until(() => chips(p), (c) => c.includes('ops'))).includes('ops'), await chips(p))
  await push(p, '/tag/bug')
  const listed = await until(() => p.$$eval('.feed-col .live-rows [data-key] [data-testid=topic-channel-pill]', (els) => els.map((el) => (el.getAttribute('href') || '').split('topic=')[1]).sort()), (h) => h.length === 2)
  check(`${w}: /tag/bug lists the topic the bar just tagged, beside the seeded one`, listed.join() === [B, F].sort().join(), listed)
}

/** Open card `msgId`'s menu (its ⋯ button) and return its entries. */
async function menuOf(p, msgId) {
  await p.evaluate((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=msg-menu-btn]`)?.click(), msgId)
  return until(() => p.$$eval('[data-testid=msg-menu] [role=menuitem]', (els) => els.map((el) => ({ id: el.getAttribute('data-testid'), off: el.getAttribute('aria-disabled'), title: el.getAttribute('title') || '' }))), (m) => m.length > 0)
}

async function cardMenu(p, w) {
  await push(p, '/channel/alerts')
  await until(() => p.$(`aside[data-pane=topic]`).then((el) => !el), Boolean)
  await p.waitForSelector(`.spool-main article.msg[data-msg-id="${F_MSG}"]`, { timeout: STEP })
  const items = await menuOf(p, F_MSG)
  const tags = items.find((i) => i.id === 'msg-menu-edit-tags')
  check(`${w}: the card menu lists Edit tags, enabled for a non-author member`, tags && tags.off !== 'true', items.map((i) => i.id))
  await tap(p, '[data-testid=msg-menu] [data-testid=msg-menu-edit-tags]')
  check(`${w}: Edit tags opens the topic and focuses the tag input`, (await until(() => focused(p), (f) => f === 'topic-tag-input')) === 'topic-tag-input', [await focused(p), await p.evaluate(() => location.search)])
  await p.keyboard.press('Escape')
}

async function lobbyLocked(p, w) {
  await push(p, '/channel/lobby')
  await p.waitForSelector(`.spool-main article.msg[data-msg-id]`, { timeout: STEP }).catch(() => null)
  const id = await p.evaluate((task) => [...document.querySelectorAll('.spool-main article.msg')].find((el) => el.querySelector('[data-testid=msg-menu-btn]') && (el.getAttribute('data-task-id') === task || el.dataset.msgId === task))?.dataset.msgId || '', A)
  const items = id ? await menuOf(p, id) : []
  const tags = items.find((i) => i.id === 'msg-menu-edit-tags')
  check(`${w}: on the lobby task Edit tags is listed DISABLED with the place reason`, tags && tags.off === 'true' && /channel topic/.test(tags.title), tags || items.map((i) => i.id))
  await p.keyboard.press('Escape')
}

/** SPL-7359: a demo visitor's card menu on #alerts lists no Edit tags; on a phone Open stays. */
async function demoMenu(browser, width, height) {
  const w = `${width} demo`
  const p = await open(browser, width, height, '/channel/alerts', { role: 'demo_user', permissions: ['topics.read'] })
  await p.waitForSelector(`.spool-main article.msg[data-msg-id="${F_MSG}"]`, { timeout: STEP }).catch(() => null)
  const items = await menuOf(p, F_MSG)
  const got = items.map((i) => i.id)
  check(`${w}: the card menu opens`, items.length > 0, got)
  check(`${w}: a demo visitor's card menu has no Edit tags (not even disabled)`, items.length > 0 && !got.includes('msg-menu-edit-tags'), items)
  if (width < 821) check(`${w}: Open keeps its slot in the phone sheet`, got.includes('msg-menu-open'), got)
  await p.keyboard.press('Escape')
  await p.close()
}

async function phone(browser) {
  const p = await open(browser, 390, 844, '/channel/alerts')
  await chipsAndMember(p, '390')
  /* SPL-7320 / SPL-7386: open tags via +T, check 44 px targets and save via +T on phone */
  const add = await p.$eval(ADD, (el) => {
    const s = getComputedStyle(el, '::before')
    return s.content === 'none' ? [0, 0] : [Math.round(parseFloat(s.width)), Math.round(parseFloat(s.height))]
  }).catch(() => [0, 0])
  await tap(p, ADD)
  await p.waitForSelector(`${BAR} [data-testid=topic-tag-input]`, { timeout: STEP }).catch(() => null)
  const x = await box(p, `${BAR} [data-testid=topic-tag-remove]`)
  const link = await box(p, `${BAR} [data-testid=topic-tag-chip] a`)
  check('390: + Add tag, a chip and its x are 44 px targets', add[0] >= 44 && add[1] >= 44 && x[0] >= 44 && x[1] >= 44 && link[1] >= 44, { add, x, link })
  const font = await p.$eval(`${BAR} [data-testid=topic-tag-input]`, (el) => [getComputedStyle(el).fontSize, getComputedStyle(document.documentElement).fontSize]).catch(() => ['', ''])
  check('390: the tag input is 1rem and at least 16 px (no iOS zoom)', font[0] === font[1] && parseFloat(font[0]) >= 16, font)
  await p.keyboard.type('ops')
  await p.keyboard.press('Enter')
  check('390: a tag added on the phone', (await until(() => chips(p), (c) => c.includes('ops'))).includes('ops'), await chips(p))
  await cardMenu(p, '390')
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-editor-390.png` })
  await p.close()
}

const server = await startServer()
const browser = await launch()
const errors = []
try {
  console.log('-- 1440x900')
  const d = await open(browser, 1440, 900, '/channel/alerts')
  d.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await chipsAndMember(d, '1440')
  await nearAndCreate(d, '1440')
  await keysAndRemove(d, '1440')
  await live(d, '1440')
  await cardMenu(d, '1440')
  await lobbyLocked(d, '1440')
  if (process.env.SHOT_DIR) await d.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-editor-1440.png` })
  await d.close()

  console.log('-- 390x844 phone')
  await phone(browser)

  console.log('-- demo visitor, 1440x900 and 390x844')
  await demoMenu(browser, 1440, 900)
  await demoMenu(browser, 390, 844)
  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  check('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `topic-tags-editor: ${failed} FAILED` : `topic-tags-editor: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
