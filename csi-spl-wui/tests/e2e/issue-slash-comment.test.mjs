// SPL-10412 (owner HUM-10, t1 ca30bb92, msg 74f36a1a): "/" in an open issue puts
// the cursor in its Comment field, as it does with the message box in a channel.
// CONTROL: on origin/master "/" does nothing in the issue dialog, so 1 and 3 fail.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-slash-comment
//   SHOTS=<dir> ... keeps a screenshot of the focused field
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'

const INPUT = '[data-test=issues-comment-input]'
const HISTORY = '[data-test=issues-talk-tab][data-value=history]'
const DIALOG = '[data-testid=ui-dialog]'
let failed = 0
const ok = (name, pass, ev) => { if (!pass) failed++; console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(ev ?? '')}`) }
const until = (p, fn, ...a) => p.waitForFunction(fn, { timeout: 5000 }, ...a).then(() => true, () => false)
const inField = (p) => until(p, (s) => document.activeElement?.matches(s), INPUT)
const look = (p) => p.evaluate((s) => {
  const el = document.querySelector(s)
  const r = el?.getBoundingClientRect()
  return {
    value: el?.value, focus: document.activeElement === el, active: document.activeElement?.dataset.value || document.activeElement?.dataset.testid,
    onTop: Boolean(r) && [r.top + 4, r.bottom - 4].every((y) => document.elementFromPoint(r.x + r.width / 2, y) === el),
    comments: document.querySelectorAll('[data-test=issues-comment]').length,
  }
}, INPUT)
async function open(p, base, key) {
  await p.goto(`${base}/issues?issue=${key}`, { waitUntil: 'load' })
  await p.waitForSelector(`${DIALOG} ${INPUT}`)
  await until(p, (d) => document.querySelector(d)?.contains(document.activeElement), DIALOG)
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  const p = await browser.newPage()
  await setPageViewport(p, { width: 1440, height: 900 })
  await p.evaluateOnNewDocument(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1', message_order: 'newest-last' }))
    localStorage.setItem('spool.mock.issues-seed', '2')
  })
  await open(p, server.base, 'SPL-2')
  await p.keyboard.press('/')
  let went = await inField(p)
  let s = await look(p)
  ok('1 "/" focuses the empty Comment field, in view', went && s.value === '' && s.onTop, s)
  if (process.env.SHOTS) await p.screenshot({ path: join(process.env.SHOTS, 'issue-slash-comment.png') })
  await p.keyboard.type('a/b')
  s = await look(p)
  ok('2 "/" typed in the field is text', s.value === 'a/b', s)

  await open(p, server.base, 'SPL-2')
  await p.click(HISTORY)
  await until(p, (i) => !document.querySelector(i), INPUT)
  await p.keyboard.press('/')
  went = await inField(p)
  ok('3 from History "/" shows Discussion and focuses the field', went, await look(p))
  await p.keyboard.type('left here')
  const before = (await look(p)).comments
  await p.keyboard.press('Escape')
  s = await look(p)
  ok('4 Escape goes back to the tab, the text stays, unsent', !s.focus && s.active === 'history' && s.value === 'left here' && s.comments === before, s)
  await p.keyboard.press('Escape')
  ok('5 a second Escape closes the issue', await until(p, (d) => !document.querySelector(d), DIALOG))
  await p.evaluate(() => document.querySelector('[data-test=issues-row][data-key=SPL-3]')?.click())
  await p.waitForSelector(`${DIALOG} ${INPUT}`)
  s = await look(p)
  ok('6 the text is not in the next issue', s.value === '', s)
} catch (e) { ok('the run', false, String(e)) } finally {
  await browser.close()
  await server.stop()
}
process.exit(failed ? 1 : 0)
