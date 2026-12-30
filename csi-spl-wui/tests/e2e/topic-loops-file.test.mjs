// Spec 182 section 13 (SPL-9876; HUM-10, t1 4d943c08 msgs 81d8d4c5, 274c9042,
// 5d5d9809, 233ea2ed, 06d1a48d): the loops of a discussion to and from one
// YAML file, in Chrome on the mock.
//
//   1  the list's footer is three icon buttons of one size, in the order
//      Add loop, Export loops, Import loops, no visible text, each with its
//      words as hover text and aria-label; Tab reaches them in that order;
//      with no loops there is nothing to export; dark and light
//   2  Add loop still opens the form
//   3  Export saves <channel>-<topic8>-loops.yaml: the config of both loops,
//      the long prompt a block scalar, no id, author or run state
//   4  Import of that file into another topic shows both loops and writes
//      nothing until Add loops; then that topic has the same loops, in order,
//      the paused one paused; exporting it gives the same text
//   5  the same file again: both skipped as duplicates, nothing to add
//   6  a bad file (no YAML; version 2) is refused with its reason and nothing
//      is written; a file with one good and one bad loop adds the good one only
//   7  a refused write says how far it came and names the loop
//   8  390 px: the three buttons are 44 px targets, no x-scroll
//
// Run:
//   node tests/e2e/topic-loops-file.test.mjs
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-loops-file.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const CH = 'spl-9876-loops'
const PROMPT = '# Daily check\n\n- read: the "log"\n    indented\n\nDone'
const CLAIMS = { hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }
const LABELS = ['Add loop', 'Export loops', 'Import loops']
if (OUT) mkdirSync(OUT, { recursive: true })
const files = mkdtempSync(join(tmpdir(), 'loops-file-'))

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const id = (x) => `[data-testid=${x}]`

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
      return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const card = (msgId) => `.spool-main article.msg[data-msg-id="${msgId}"]`
const shown = (p, sel) => p.waitForFunction((s) => document.querySelector(s)?.offsetParent, { timeout: 8000 }, sel).then(() => true, () => false)
const gone = (p, sel) => p.waitForFunction((s) => !document.querySelector(s), { timeout: 8000 }, sel).then(() => true, () => false)
const texts = (p, sel) => p.evaluate((s) => [...document.querySelectorAll(s)].map((e) => e.textContent.replace(/\s+/g, ' ').trim()), sel)

/** The card's menu, Discussion loops…, until the list is read. */
async function openLoops(p, msgId) {
  for (let i = 0; i < 4; i++) {
    await p.evaluate((s) => document.querySelector(`${s} [data-testid=msg-menu-btn]`)?.click(), card(msgId))
    if (await shown(p, id('msg-menu-topic-loops'))) await p.evaluate((s) => document.querySelector(s)?.click(), id('msg-menu-topic-loops'))
    if (await shown(p, `${id('topic-loops-add')}:not([disabled])`)) return true
  }
  return false
}
async function closeLoops(p) {
  await p.keyboard.press('Escape')
  await gone(p, id('topic-loops'))
}

/** The footer's buttons as drawn. */
const footer = (p) => p.evaluate(() => [...document.querySelectorAll('.topic-loops__actions button')].map((b) => {
  const r = b.getBoundingClientRect()
  return { label: b.getAttribute('aria-label'), title: b.title, text: b.textContent.trim(), icon: b.querySelector('svg')?.dataset.icon, x: r.x, w: r.width, h: r.height, off: b.disabled }
}))

/** Export, the saved file's name and text (the blob the page hands the browser). */
async function exported(p) {
  await p.evaluate(() => {
    window.__saved = null
    if (window.__savedHook) return
    window.__savedHook = true
    const make = URL.createObjectURL.bind(URL)
    let last = null
    URL.createObjectURL = (b) => { last = b; return make(b) }
    HTMLAnchorElement.prototype.click = function click() {
      const name = this.download
      void last.text().then((text) => { window.__saved = { name, text } })
    }
  })
  await p.click(id('loops-export'))
  await p.waitForFunction(() => window.__saved, { timeout: 8000 })
  return p.evaluate(() => window.__saved)
}

async function pickFile(p, name, text) {
  const path = join(files, name)
  writeFileSync(path, text)
  await (await p.$(id('loops-import-file'))).uploadFile(path)
}
const errorText = async (p) => ((await shown(p, id('topic-loops-error'))) ? (await texts(p, id('topic-loops-error')))[0] : '')
const rowTitles = (p) => texts(p, id('topic-loops-row-title'))

async function addLoop(p, trigger, prompt, field) {
  await p.click(id('topic-loops-add'))
  const form = await shown(p, id('topic-loops-form'))
  await p.click(id(`topic-loops-trigger-${trigger}`))
  if (field) await p.type(id(field[0]), field[1])
  await p.evaluate((s, v) => {
    const t = document.querySelector(s)
    t.value = v
    t.dispatchEvent(new Event('input', { bubbles: true }))
  }, id('topic-loops-prompt'), prompt)
  await p.click(id('topic-loops-save'))
  await gone(p, id('topic-loops-form'))
  await shown(p, `${id('topic-loops-add')}:not([disabled])`)
  return form
}

async function theme(p, name) {
  await p.evaluate((n) => { document.documentElement.dataset.theme = n }, name)
  await p.hover(id('loops-export'))
  if (OUT) await p.screenshot({ path: `${OUT}/loops-footer-${name}.png` })
}

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((claims) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', 'everyone')
      localStorage.setItem('spool.mock.role', 'developer')
    } catch { /* about:blank */ }
  }, CLAIMS)
  await p.goto(`${srv.base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV })
  const [one, two] = await p.evaluate(async (CH) => {
    const g = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
    const ch = g.$pinia._s.get('channel')
    await ch.createChannel(CH)
    await g.$router.push('/channel/' + CH)
    await new Promise((r) => setTimeout(r, 500))
    const out = []
    for (const text of ['SPL-9876 the first topic', 'SPL-9876 the second topic']) {
      const m = await ch.send(text, undefined, undefined, undefined, 1)
      out.push({ msg: m.msg_id, task: m.task_id })
    }
    return out
  }, CH)
  await p.waitForSelector(card(two.msg), { timeout: 10000 })

  /* ---- 1. three icon buttons ---------------------------------------------- */
  ok('1 the dialog opens', await openLoops(p, one.msg))
  let f = await footer(p)
  ok('1 the order is Add loop, Export loops, Import loops', same(f.map((b) => b.label), LABELS), f)
  ok('1 the hover texts are the same words', same(f.map((b) => b.title), LABELS), f)
  ok('1 icons only: a loop with a plus, a tray down, a tray up', same(f.map((b) => [b.text, b.icon]), [['', 'loop-add'], ['', 'download'], ['', 'upload']]), f)
  ok('1 one size, left to right', f.length === 3 && f.every((b) => b.w === f[0].w && b.h === f[0].h) && f[0].x < f[1].x && f[1].x < f[2].x, f)
  ok('1 nothing to export yet', f[1]?.off === true && f[2]?.off === false, f)

  /* ---- 2. Add loop opens the form ------------------------------------------ */
  ok('2 Add loop opens the form', await addLoop(p, 'every_n_minutes', PROMPT))
  await addLoop(p, 'post_has_keyword', 'say it', ['topic-loops-keyword', 'on'])
  await p.evaluate((s) => document.querySelectorAll(s)[1]?.click(), id('topic-loops-pause'))
  await p.waitForFunction((s) => document.querySelectorAll(s)[1]?.textContent.trim() === 'Paused', { timeout: 8000 }, id('topic-loops-row-state'))
  await shown(p, `${id('loops-export')}:not([disabled])`)
  await p.focus(id('topic-loops-add'))
  const order = []
  for (let i = 0; i < 3; i++) {
    order.push(await p.evaluate(() => document.activeElement?.getAttribute('aria-label')))
    await p.keyboard.press('Tab')
  }
  ok('1 Tab reaches the three in order', same(order, LABELS), order)
  await theme(p, 'light')
  await theme(p, 'dark')

  /* ---- 3. export ------------------------------------------------------------ */
  const titles = await rowTitles(p)
  const saved = await exported(p)
  ok('3 the file is <channel>-<topic8>-loops.yaml', saved.name === `${CH}-${one.task.slice(0, 8)}-loops.yaml`, saved.name)
  ok('3 it holds the config of both loops, the long prompt as a block', saved.text === [
    'version: 1', 'loops:',
    '  - prompt: |-', '      # Daily check', '', '      - read: the "log"', '          indented', '', '      Done',
    '    triggers:', '      - every_n_minutes', '    interval_min: 30', '    paused: false',
    '  - prompt: say it', '    triggers:', '      - post_has_keyword', '    keyword: \'on\'', '    paused: true', '',
  ].join('\n'), saved.text)
  await closeLoops(p)

  /* ---- 4. into another topic ------------------------------------------------- */
  ok('4 the second topic has no loops', (await openLoops(p, two.msg)) && (await shown(p, id('topic-loops-empty'))))
  await pickFile(p, 'good.yaml', saved.text)
  ok('4 the preview shows', await shown(p, id('loops-import-preview')))
  const rows = await texts(p, id('loops-import-add-row'))
  ok('4 it lists both loops, the second paused, none skipped', rows.length === 2 && rows[0].includes('# Daily check') && rows[1].includes('Paused')
    && same(await texts(p, id('loops-import-add')), ['Loops to add: 2']) && !(await texts(p, id('loops-import-skip'))).length, rows)
  if (OUT) await p.screenshot({ path: `${OUT}/loops-preview.png` })
  await p.click(id('loops-import-cancel'))
  ok('4 Cancel writes nothing', (await shown(p, id('topic-loops-empty'))) && !(await rowTitles(p)).length)
  await pickFile(p, 'good.yaml', saved.text)
  await shown(p, id('loops-import-preview'))
  await p.click(id('loops-import-confirm'))
  await shown(p, `${id('loops-export')}:not([disabled])`)
  ok('4 Add loops: the same loops in the same order', same(await rowTitles(p), titles), await rowTitles(p))
  ok('4 the paused one is paused', same(await texts(p, id('topic-loops-row-state')), ['On', 'Paused']), await texts(p, id('topic-loops-row-state')))
  ok('4 its export is the same text', (await exported(p)).text === saved.text)

  /* ---- 5. again: duplicates ---------------------------------------------------- */
  await pickFile(p, 'good.yaml', saved.text)
  await shown(p, id('loops-import-preview'))
  const skipped = await texts(p, id('loops-import-skip-row'))
  ok('5 both are skipped as duplicates and named', skipped.length === 2 && skipped.every((r) => r.includes('already in the list')) && skipped[1].includes('say it'), skipped)
  ok('5 there is nothing to add', await p.evaluate((s) => document.querySelector(s)?.disabled, id('loops-import-confirm')))
  await p.click(id('loops-import-cancel'))

  /* ---- 6. bad files -------------------------------------------------------------- */
  await pickFile(p, 'bad.yaml', 'version: 1\n  loops: [')
  ok('6 no YAML: refused with the reason', (await errorText(p)) === 'This is not a readable YAML file.', await errorText(p))
  await pickFile(p, 'v2.yaml', saved.text.replace('version: 1', 'version: 2'))
  await p.waitForFunction((s) => document.querySelector(s)?.textContent.includes('version 1'), { timeout: 8000 }, id('topic-loops-error')).catch(() => {})
  ok('6 another version: refused with the version it reads', (await errorText(p)) === 'This file is not a loops export of version 1.', await errorText(p))
  ok('6 nothing is written and no preview shows', same(await rowTitles(p), titles) && !(await p.$(id('loops-import-preview'))))
  await pickFile(p, 'mixed.yaml', 'version: 1\nloops:\n  - {prompt: too often, triggers: [every_n_minutes], interval_min: 1}\n  - {prompt: hourly, triggers: [every_hour]}\n')
  await shown(p, id('loops-import-preview'))
  ok('6 a bad loop is skipped with the form\'s own reason', same(await texts(p, `${id('loops-import-skip-row')} .loops-import__reason`), ['Choose 5 to 1440 minutes.']))

  /* ---- 7. a refused write ----------------------------------------------------------- */
  await p.evaluate(() => localStorage.setItem('spool.mock.loops-fault', JSON.stringify('not_allowed')))
  await p.click(id('loops-import-confirm'))
  const why = await errorText(p)
  ok('7 a refused write says how far it came, and which loop', why === 'Stopped after 0 of 1 loops, at “Every hour”. You may not change the loops of this topic.', why)
  ok('7 the list is as it was', same(await rowTitles(p), titles))
  f = await footer(p)
  ok('7 who may not change the loops may still export, and is told why not the rest', same(f.map((b) => b.off), [true, false, true]) && same(f.map((b) => b.label), LABELS) && /archive setting/.test(f[2].title), f)
  await p.evaluate(() => localStorage.removeItem('spool.mock.loops-fault'))
  await closeLoops(p)

  /* ---- 8. a phone's width --------------------------------------------------------------- */
  await openLoops(p, two.msg)
  await p.setViewport({ width: 390, height: 844 })
  await p.waitForFunction(() => document.querySelector('.topic-loops__actions button')?.getBoundingClientRect().height >= 44, { timeout: 8000 }).catch(() => {})
  f = await footer(p)
  const wide = await p.evaluate(() => document.querySelector('[data-testid=ui-dialog]').scrollWidth > innerWidth || document.documentElement.scrollWidth > innerWidth)
  ok('8 at 390 px each is a 44 px target, in order, no x-scroll', f.length === 3 && f.every((b) => b.w >= 44 && b.h >= 44) && f[0].x < f[1].x && f[2].x + f[2].w <= 390 && !wide, { f, wide })
  if (OUT) await p.screenshot({ path: `${OUT}/loops-phone.png` })

  ok('no page errors', errors.length === 0, errors)
} catch (e) {
  ok('the run ended without an exception', false, String(e).slice(0, 300))
} finally {
  await browser.close()
  await srv.stop()
  rmSync(files, { recursive: true, force: true })
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
