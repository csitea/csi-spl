// SPL-9878 (HUM-24, csitea ce02d5ba, msg 9925b44c: "the writing field puts the
// letters one on top of the other, not as text"): the target chip, "Draft
// saved" and the multicast line all take their width from the text. In a
// narrow column they left it 0 px and every letter stood on its own row.
//   A  1280x900, bottom dock, a topic with a 120-character title open beside
//      the list, the draft note: "Здравейте" on one row, the text at least
//      TEXT_MIN px wide, the chip cut short with its full name in its title,
//      the chip, the text and the note clear of each other
//   B  821x900, the same place, two topics ticked: the same with both notes,
//      and both Clear buttons inside their notes
//   C  A again with a draft of two lines: every word stays whole
// Red control: before SPL-9878 A and B gave a 0 px text and 9 rows.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e composer-text-room   # what CI does
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = 'form.composer.omnibox--bottom textarea'
const WORD = 'Здравейте'
const TITLE = `${'long title '.repeat(10)}0123456789`
/* --text-min, 8rem */
const TEXT_MIN = 128

const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(ev)}`)
}

/** Text in the box, then its content width, its rows and the boxes beside it once they hold still. */
async function type(p, text, notes) {
  await p.$eval(BOX, (el, v) => { el.focus(); el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })) }, text)
  for (const n of notes) await p.waitForSelector(`${BOX.split(' ')[0]} ${n}`, { visible: true, timeout: 10000 })
  await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
  return p.$eval(BOX, (el) => {
    const cs = getComputedStyle(el)
    const pad = (k) => parseFloat(cs[k])
    /* rows: a copy of the field at its own width, against one letter's height */
    const copy = el.cloneNode()
    copy.style.cssText = `position:absolute;visibility:hidden;field-sizing:fixed;min-height:0;height:0;width:${el.getBoundingClientRect().width}px`
    el.after(copy)
    const high = (v) => { copy.value = v; return copy.scrollHeight - pad('paddingTop') - pad('paddingBottom') }
    const rows = Math.round(high(el.value) / high('i'))
    copy.remove()
    const field = el.closest('.omnibox-field')
    const box = (s) => {
      const r = field.querySelector(s)?.getBoundingClientRect()
      return r ? [Math.round(r.left), Math.round(r.right)] : null
    }
    const t = el.getBoundingClientRect()
    const chip = field.querySelector('.composer-target-chip')
    return {
      width: Math.round(el.clientWidth - pad('paddingLeft') - pad('paddingRight')),
      rows,
      multi: field.classList.contains('is-multiline'),
      text: [Math.round(t.left + pad('paddingLeft')), Math.round(t.right - pad('paddingRight'))],
      chip: box('.composer-target-chip'),
      cut: chip.scrollWidth > chip.clientWidth,
      full: chip.title,
      draft: box('.composer-draft-state'),
      draftClear: box('.composer-draft-state__clear'),
      mc: box('.composer-multicast'),
      mcClear: box('.composer-multicast__clear'),
    }
  })
}
const inside = (a, b) => Boolean(a && b) && a[0] >= b[0] && a[1] <= b[1]

const srv = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  const p = await browser.newPage()
  p.setDefaultTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument(() => {
    try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', composer_position: 'bottom' })) } catch { /* private mode */ }
  })
  await p.setViewport({ width: 1280, height: 900 })
  await p.goto(`${srv.base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForFunction(() => document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel'))
  const ids = await p.evaluate(async (title) => {
    const store = (n) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get(n)
    store('session').adopt({ ...(store('session').claims || {}), composer_position: 'bottom' })
    const out = []
    for (const t of [title, 'other']) out.push((await store('channel').send(t, undefined, undefined, undefined, 1)).task_id)
    store('channel').refresh = async () => {}
    await store('topic').openTopic(out[0])
    return out
  }, TITLE)
  await p.waitForSelector('form.composer.omnibox--bottom[data-mode=thread]')

  const a = await type(p, WORD, ['.composer-draft-state'])
  ok('A the text keeps its minimum width beside a long name and the draft note', a.width >= TEXT_MIN, a)
  ok('A "Здравейте" stands on one row', a.rows === 1, { rows: a.rows })
  ok('A the chip is cut short, its full name in its title', a.cut && a.full.includes(TITLE.trim()), { cut: a.cut, full: a.full })
  ok('A chip, text and note are clear of each other', a.chip[1] <= a.text[0] && a.text[1] <= a.draft[0] && inside(a.draftClear, a.draft), a)

  const c = await type(p, `${WORD}\n${WORD}`, ['.composer-draft-state'])
  ok('C two lines are two rows, the chip on its own row clear of the note', c.multi && c.rows === 2 && c.width >= TEXT_MIN && c.chip[1] <= c.draft[0], c)

  await p.setViewport({ width: 821, height: 900 })
  await p.evaluate((ids) => {
    const sel = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topicSelect')
    for (const id of ids) sel.toggle({ task_id: id, channel: 'alerts', title: id }, true)
  }, ids)
  const b = await type(p, WORD, ['.composer-draft-state', '.composer-multicast'])
  ok('B both notes at 821 px: the text keeps its minimum width, one row', b.width >= TEXT_MIN && b.rows === 1, b)
  ok('B both notes keep their Clear, clear of the text and each other',
    b.text[1] <= b.draft[0] && b.draft[1] <= b.mc[0] && inside(b.draftClear, b.draft) && inside(b.mcClear, b.mc), b)
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r).length
console.log(`\ncomposer-text-room: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
