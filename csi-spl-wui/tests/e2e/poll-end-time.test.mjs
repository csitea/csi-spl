// SPL-9830 (owner HUM-10, msg 976b7ee7 "this poll is outdated"): a poll form
// may carry its end time, `Ends: 2026-12-26T10:30Z`. In Chrome, on the mock
// tenant:
//   390, 1440  a form that ends later says "Answer by <time>" and takes a tap;
//              one that has ended says so, its options and "Chat about this"
//              are off, and a tap on them posts nothing and picks nothing; a
//              form without the line shows no time and takes a tap
//              the end shows also on a card cut to its height
//   390        a checkbox form that ends while the page is open: the pick goes
//              out before the end, then the form turns over by itself
//   390        the Unanswered polls view lists the open form, not the ended one
//   360, 412   the longest of the locales' two texts fits the form
//
// RED CONTROL: with pollEnded always false the ended form stays open, a tap on
// it posts an answer, and the view lists it.
// RED CONTROL (SPL-10048), a slow runner: each requestAnimationFrame 80 ms late and
// 200 ms between press()'s measure and its click; without press()'s key and wait
// the tap on "No end?" misses, and `answered` times out as in CI.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/poll-end-time.test.mjs
//   SHOT_DIR=<dir> saves the ended form at each width
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const WAIT = 15000
const SHOT_DIR = process.env.SHOT_DIR || ''
const VIEW_ID = '00000000-0000-4000-8000-000000000001'
const VIEWS = [{ view_id: VIEW_ID, name: 'Unanswered polls', q: 'has:poll is:unanswered', sort: 'newest', types: null, builtin: true }]
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const id = (x) => `[data-testid=${x}]`
const at = (s) => new Date(Date.now() + s * 1000).toISOString().slice(0, 19)
const form = (q, end, [l, r] = '()') => '```poll\n' + `${q}\n${l}A${r} Yes\n${l}B${r} No\n${end ? `Ends: ${end}Z\n` : ''}` + '```'

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

/* each body is a topic of its own from an agent; -> their message ids */
async function open(browser, base, path, width, bodies) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.on('pageerror', (e) => check(`${width}: no page error`, false, String(e).slice(0, 200)))
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  const rows = bodies.map((body, i) => ({ v: 1, msg_id: crypto.randomUUID(), task_id: crypto.randomUUID(), ts: `${at(-60 * (i + 1))}Z`, from: 'c-010', to: '', kind: 'note', body, files: [], channel: 'alerts', parent_task_id: null, is_parent: 1 }))
  await p.evaluateOnNewDocument((s) => {
    localStorage.setItem('spool.mock.session', JSON.stringify(s.session))
    localStorage.setItem('spool.mock.views', JSON.stringify(s.views))
    if (!localStorage.getItem('spool.mock.extra-messages')) localStorage.setItem('spool.mock.extra-messages', JSON.stringify(s.rows))
  }, { session: SESSION, views: VIEWS, rows })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  return { p, ctx, ids: rows.map((r) => r.msg_id) }
}
const sel = (m) => `.spool-main ${id('poll-form')}[data-poll-id="${m}"]`

/* what the reader sees of form m */
const state = (p, m) => p.$eval(sel(m), (f) => ({
  text: f.querySelector('[data-testid=poll-ends]')?.textContent.trim() || '',
  over: f.dataset.pollEnded === 'true',
  off: [...f.querySelectorAll('input')].every((i) => i.matches(':disabled')),
  on: [...f.querySelectorAll('input')].every((i) => !i.matches(':disabled')),
  picked: [...f.querySelectorAll('input:checked')].map((i) => i.value).join(),
}))
const answers = (p, m) => p.evaluate((m) => (document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia.state.value.channel.messages || [])
  .map((x) => String(x.body || '')).filter((b) => b.includes(`Poll: ${m}`)).length, m)
const press = async (p, m, what) => {
  const h = await p.waitForSelector(`${sel(m)} ${id(what)}`, { timeout: WAIT })
  /* SPL-10048: a form just answered holds its place on screen (PollForm.vue holdPlace)
     until the reader's own touch, wheel or key; a scroll by script is none of them, so
     the page went back between the measure and the tap, which hit another form. A key
     ends the hold; then the tap waits until the option stands still for 5 frames */
  await p.keyboard.press('Shift')
  await h.evaluate((e) => new Promise((done) => {
    e.scrollIntoView({ block: 'center' })
    let [last, same] = [NaN, 0]
    const look = () => {
      const y = e.getBoundingClientRect().top
      same = y === last ? same + 1 : 0
      last = y
      if (same < 5) requestAnimationFrame(look)
      else done()
    }
    requestAnimationFrame(look)
  }))
  const b = await h.boundingBox()
  await p.mouse.click(b.x + 12, b.y + b.height / 2)
}
const answered = (p, m) => p.waitForFunction((s) => document.querySelector(`${s} [data-testid=poll-state]`)?.dataset.state === 'sent', { timeout: WAIT }, sel(m))

async function shows(browser, base, width) {
  const { p, ctx, ids } = await open(browser, base, '/channel/alerts', width, [form('Later?', at(3600)), form('Over?', at(-3600)), form('No end?', '')])
  const [later, over, plain] = ids
  for (const m of ids) await p.waitForSelector(sel(m), { timeout: WAIT })
  const [a, b, c] = [await state(p, later), await state(p, over), await state(p, plain)]
  check(`${width}: a form that ends later says when, and is open`, /^Answer by \d{4}-\d\d-\d\d \d\d:\d\d$/.test(a.text) && a.on && !a.over, a)
  check(`${width}: a form past its end says it ended, and is off`, /^Ended \d{4}-\d\d-\d\d \d\d:\d\d\. No more answers\.$/.test(b.text) && b.off && b.over, b)
  check(`${width}: control: a form without the line shows no time and is open`, c.text === '' && c.on && !c.over, c)
  const seen = await p.$eval(`${sel(over)} ${id('poll-ends')}`, (e) => {
    e.scrollIntoView({ block: 'center' })
    const r = e.getBoundingClientRect()
    return e.contains(document.elementFromPoint(r.left + 5, r.bottom - 3))
  })
  check(`${width}: the end shows on a card cut to its height`, seen)
  if (SHOT_DIR) await (await p.$(sel(over))).screenshot({ path: join(SHOT_DIR, `poll-ended-${width}.png`) })
  await press(p, over, 'poll-option')
  /* the taps on the open forms come after: once they are answered, one on the ended form would be too */
  for (const m of [later, plain]) {
    await press(p, m, 'poll-option')
    await answered(p, m)
  }
  check(`${width}: taps on the ended form pick and post nothing`, (await state(p, over)).picked === '' && await answers(p, over) === 0, { posts: await answers(p, over) })
  check(`${width}: a tap on each open form posts its answer`, await answers(p, later) === 1 && await answers(p, plain) === 1)
  await press(p, over, 'poll-chat')
  await new Promise((r) => setTimeout(r, 500)) // a negative: time for a topic to open, were it to
  check(`${width}: "Chat about this" of the ended form opens nothing`, !new URL(p.url()).search.includes('topic') && (await state(p, over)).picked === '', p.url())
  await ctx.close()
}

/* the lock-in of a one-question checkbox form is 45 s: past this end */
async function turnsOver(browser, base) {
  const { p, ctx, ids: [m] } = await open(browser, base, '/channel/alerts', 390, [form('Soon?', at(20), '[]')])
  await press(p, m, 'poll-option')
  const before = await state(p, m)
  check('390: before its end the form is open and holds the pick', !before.over && before.picked === 'A', before)
  await p.waitForFunction((s) => document.querySelector(s)?.dataset.pollEnded === 'true', { timeout: 30000 }, sel(m))
  const after = await state(p, m)
  check('390: the open page turns over at the end; the pick went out before it', after.off && after.picked === 'A' && await answers(p, m) === 1, { ...after, posts: await answers(p, m) })
  check('390: no Send is left', !(await p.$(`${sel(m)} ${id('poll-send')}`)))
  await ctx.close()
}

async function view(browser, base) {
  const { p, ctx, ids } = await open(browser, base, `/views/v/${VIEW_ID}`, 390, [form('Later?', at(3600)), form('Over?', at(-3600)), form('No end?', '')])
  await p.waitForSelector('[data-test=view-hit]', { timeout: WAIT })
  const keys = await p.$$eval('[data-test=view-hit]', (els) => els.map((e) => e.dataset.key.replace('messages:', '')))
  check('390: Unanswered polls lists the open forms, not the ended one', keys.includes(ids[0]) && keys.includes(ids[2]) && !keys.includes(ids[1]), ids.map((m) => keys.includes(m)))
  await ctx.close()
}

const LOCALES = Object.fromEntries(readdirSync(new URL('../../i18n/locales', import.meta.url)).map((f) => [f.replace('.json', ''), JSON.parse(readFileSync(new URL(`../../i18n/locales/${f}`, import.meta.url), 'utf8')).poll]))
const longest = (key) => Object.keys(LOCALES).reduce((a, b) => (LOCALES[b][key].length > LOCALES[a][key].length ? b : a))

async function fits(browser, base, width) {
  for (const [key, end] of [['answer_by', at(3600)], ['ended', at(-3600)]]) {
    const code = longest(key)
    const { p, ctx, ids: [m] } = await open(browser, base, `/${code}/channel/alerts`, width, [form('?', end)])
    await p.waitForSelector(`${sel(m)} ${id('poll-ends')}`, { timeout: WAIT })
    const box = await p.$eval(`${sel(m)} ${id('poll-ends')}`, (e) => {
      const [r, f] = [e.getBoundingClientRect(), e.closest('form').getBoundingClientRect()]
      return { text: e.textContent.trim(), inside: r.left >= f.left && r.right <= f.right && r.bottom <= f.bottom, cut: e.scrollWidth > e.clientWidth, wide: document.documentElement.scrollWidth > innerWidth }
    })
    check(`${width}: ${key} in ${code}, the longest, fits`, box.inside && !box.cut && !box.wide && box.text.startsWith(LOCALES[code][key].split('{time}')[0].trim()), box)
    await ctx.close()
  }
}

const puppeteer = await loadPuppeteer()
const { base, stop } = await startServer()
const browser = await puppeteer.launch({ headless: true, executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', args: CHROME_LAUNCH_ARGS })
try {
  await shows(browser, base, 390)
  await shows(browser, base, 1440)
  await turnsOver(browser, base)
  await view(browser, base)
  await fits(browser, base, 360)
  await fits(browser, base, 412)
} finally {
  await browser.close()
  await stop?.()
}
const failed = results.filter((r) => !r.ok)
console.log(`poll-end-time: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
