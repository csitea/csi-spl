// SPL-9355 (spec 135 section 14.6, row P2-06c): each of the 11 fields of an
// open issue is edited in place and saved alone, at 360 px and on a computer.
// The body of the PATCH: tests/unit/issue-fields-edit.test.mjs.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-fields-edit
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WAIT = Number(process.env.WAIT ?? 5000)
const ROWS = [{ title: 'edit me', description: 'the text', attr_context: 'why', attr_scope: 'old scope', attr_type: 'Bug' }]
const READER = { role: 'visitor', permissions: ['topics.read', 'notes.send'] }
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const row = (f) => `[data-test=issues-fields] [data-field=${f}]`
const input = (f) => `[data-test=issues-edit-${f}]`
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: WAIT }, ...args).then(() => true, () => false)
const shows = (p, f, text) => wait(p, (s, t) => document.querySelector(`${s} dd`)?.textContent.trim() === t && !document.querySelector(`${s} :is(textarea, select)`), row(f), text)
const values = (p) => p.$$eval('[data-test=issues-fields] [data-field]', (rs) => Object.fromEntries(rs.map((r) => [r.dataset.field, r.querySelector('dd').textContent.trim()])))
const xScroll = (p) => p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)

async function openIssue(ctx, base, width, me) {
  const vp = { width, height: 844, isMobile: width < 800, hasTouch: width < 800 }
  const p = await ctx.newPage()
  await setPageViewport(p, vp)
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((rows, who) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
    localStorage.setItem('spool.mock.issues-due', rows)
    if (who) localStorage.setItem('spool.mock.me', who)
  }, JSON.stringify(ROWS), me ? JSON.stringify(me) : '')
  await p.goto(`${base}/issues?issue=SPL-2`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector(row('dod_ac'), { visible: true, timeout: NAV_TIMEOUT })
  return p
}
/* opens the field's input by a click on its value and types over what is there */
async function edit(p, f, text) {
  await p.click(`${row(f)} dd`)
  const el = await p.waitForSelector(input(f), { visible: true, timeout: WAIT }).catch(() => null)
  if (!el) return false
  await el.evaluate((e) => e.select())
  await p.keyboard.press('Backspace')
  if (text) await p.keyboard.type(text)
  return el.evaluate((e) => e === document.activeElement)
}
const leave = (p) => p.click('[data-test=issues-fields] dt')

async function saveCase(browser, base, width) {
  const ctx = await browser.createBrowserContext()
  const p = await openIssue(ctx, base, width)
  const before = await values(p)
  const typed = await edit(p, 'dod_ac', 'seen **green**')
  const side = await xScroll(p)
  await leave(p)
  ok(`1 ${width}: a click opens the input, a click elsewhere saves it, the other ten stay`,
    typed && await shows(p, 'dod_ac', 'seen green') && JSON.stringify({ ...await values(p), dod_ac: before.dod_ac }) === JSON.stringify(before), await values(p))
  ok(`2 ${width}: the page does not scroll sideways with an input open`, typed && !side)
  await edit(p, 'attr_scope', '')
  await leave(p)
  ok(`3 ${width}: a cleared field shows the unset text`, await shows(p, 'attr_scope', 'To be defined'))
  await p.click(`${row('attr_type')} dd`)
  await p.select(input('attr_type'), 'Chore').catch(() => {})
  await leave(p)
  ok(`4 ${width}: the type is a pick`, await shows(p, 'attr_type', 'Chore'))
  /* a save that fails: the mock stamps each update with the time */
  await p.evaluate(() => { window.iso = Date.prototype.toISOString; Date.prototype.toISOString = () => { throw new Error('refused') } })
  await edit(p, 'dod_go', 'kept text')
  await leave(p)
  const failed = await wait(p, (s, i) => document.querySelector(`${s} [role=alert]`) && document.querySelector(i)?.value === 'kept text', row('dod_go'), input('dod_go'))
  await p.evaluate(() => { Date.prototype.toISOString = window.iso })
  await p.focus(input('dod_go')).catch(() => {})
  await leave(p)
  ok(`5 ${width}: a save that fails keeps the text and says so; leaving it again saves`, failed && await shows(p, 'dod_go', 'kept text'))
  /* closed by a script, so the input is never left */
  await edit(p, 'dod_trace', 'typed, then closed')
  await p.$eval('[data-testid=ui-dialog-close], [data-testid=mobile-back]', (e) => e.click())
  await p.waitForSelector('[data-test=issues-fields]', { hidden: true, timeout: WAIT }).catch(() => {})
  await p.click(':is([data-test=issues-row], [data-test=issues-card])[data-key=SPL-2] .issues-key')
  ok(`6 ${width}: closing the issue saves a text still in its input`, await shows(p, 'dod_trace', 'typed, then closed'))
  ok(`7 ${width}: no page errors`, p.errors.length === 0, p.errors)
  await ctx.close()
}

async function othersCase(browser, base, width) {
  const ctx = await browser.createBrowserContext()
  const p = await openIssue(ctx, base, width)
  const other = await openIssue(ctx, base, width)
  await p.bringToFront()
  await p.click(`${row('attr_context')} dd`)
  await p.waitForSelector(input('attr_context'), { timeout: WAIT }).catch(() => {})
  /* the second tab has no focus: its events are made by hand */
  await p.evaluate(() => { new BroadcastChannel('spool.mock.live').onmessage = () => { window.heard = true } })
  await other.$eval(`${row('attr_context')} dd > *`, (e) => e.click()).catch(() => {})
  await other.waitForSelector(input('attr_context'), { timeout: WAIT }).catch(() => {})
  await other.$eval(input('attr_context'), (e) => {
    e.value = 'their text'
    e.dispatchEvent(new Event('input', { bubbles: true }))
    e.dispatchEvent(new FocusEvent('focusout', { bubbles: true }))
  }).catch(() => {})
  const heard = await wait(p, () => window.heard)
  await leave(p)
  /* the open issue is read again with the answer of its own next save */
  await edit(p, 'dod_ac', 'mine')
  await leave(p)
  ok(`8 ${width}: an input left as it was does not undo what somebody else saved meanwhile`, heard && await shows(p, 'dod_ac', 'mine') && await shows(p, 'attr_context', 'their text'), { heard })
  await ctx.close()
  const rctx = await browser.createBrowserContext()
  const r = await openIssue(rctx, base, width, READER)
  await r.click(`${row('dod_ac')} dd`).catch(() => {})
  ok(`9 ${width}: a reader who may not edit gets no input and no button`, await r.$$eval('[data-test=issues-fields] :is(textarea, select, input, [role=button], [tabindex])', (e) => e.length) === 0)
  await rctx.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const w of [360, 1280]) {
    await saveCase(browser, server.base, w)
    await othersCase(browser, server.base, w)
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
