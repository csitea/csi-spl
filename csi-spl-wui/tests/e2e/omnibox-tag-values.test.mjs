// Spec 196 section 8 (SPL-7387): `tag:` in the omnibox's /search mode offers
// the workspace's tag slugs as its values. The tag store is imported only when
// a `tag:` token first needs it (ci_home_gzip_kb), so the values arrive a
// moment after the operator is typed.
//
// Mock seed (spool.mock.topic-tags): billing on aaaa (#lobby), bbbb (#lobby)
// and ffff (#alerts); q4-plan on aaaa and bbbb.
//
// Checks, at 1440 px and 390 px (a phone):
//   values   "/search tag:" lists tag:billing and tag:q4-plan
//   filter   "/search tag:q4" lists tag:q4-plan only
//   pick     Tab inserts "/search tag:q4-plan "
//   issue    "/search issue" lists the issue: operator with its example, a pick
//            inserts it and a key typed after it is offered nothing (spec 212
//            5.1, SPL-9441)
//   control  "/search is:" still lists its closed values, no tag slug
//
//   BASE_URL=<generated mock bundle> node tests/e2e/omnibox-tag-values.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const F = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
const TAGS = { [A]: ['billing', 'q4-plan'], [B]: ['billing', 'q4-plan'], [F]: ['billing'] }
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const TA = 'form.composer.omnibox--global textarea'
const results = []
function check(name, pass, ev) {
  results.push({ name, ok: pass })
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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

const options = (p) => p.$$eval('[data-test=search-operators] [role=option] code', (els) => els.map((e) => e.textContent.trim()))
/* the example the issue: row shows, null without one; pick presses that row */
const issueRow = (p, pick = false) => p.$$eval('[data-test=search-operators] [role=option]', (els, press) => {
  const row = els.find((e) => e.querySelector('code')?.textContent.trim() === 'issue:')
  if (row && press) row.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }))
  return row ? (row.querySelector('.op-example')?.textContent.trim() ?? '') : null
}, pick)
const value = (p) => p.evaluate((sel) => [...document.querySelectorAll(sel)].find((el) => el.getClientRects().length > 0)?.value ?? null, TA)
/* empty the shown omnibox, then type `text` into it */
async function typeIn(p, text) {
  await p.evaluate((sel) => {
    const ta = [...document.querySelectorAll(sel)].find((el) => el.getClientRects().length > 0)
    ta.focus()
    ta.value = ''
    ta.dispatchEvent(new Event('input', { bubbles: true }))
  }, TA)
  await p.keyboard.type(text)
}

async function open(browser, viewport) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.setViewport(viewport)
  await p.evaluateOnNewDocument((tags, member) => {
    try {
      localStorage.setItem('spool.mock.topic-tags', JSON.stringify(tags))
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.was-signed-in', '1')
    } catch { /* no storage: the checks fail */ }
  }, TAGS, MEMBER)
  await p.goto(server.base + '/channel/lobby', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(TA, { visible: true, timeout: STEP }).catch(() => null)
  return { p, errors }
}

async function run(browser, tag, viewport) {
  const { p, errors } = await open(browser, viewport)
  await typeIn(p, '/search tag:')
  const all = await until(() => options(p), (o) => o.includes('tag:billing') && o.includes('tag:q4-plan'))
  check(`${tag} values: "/search tag:" lists the workspace tags`, all.includes('tag:billing') && all.includes('tag:q4-plan'), all)

  await typeIn(p, '/search tag:q4')
  const some = await until(() => options(p), (o) => o.length === 1 && o[0] === 'tag:q4-plan')
  check(`${tag} filter: "/search tag:q4" lists tag:q4-plan only`, some.length === 1 && some[0] === 'tag:q4-plan', some)

  await p.keyboard.press('Tab')
  const picked = await until(() => value(p), (v) => v === '/search tag:q4-plan ')
  check(`${tag} pick: Tab inserts the tag`, picked === '/search tag:q4-plan ', { value: picked })

  await typeIn(p, '/search issue')
  const ops = await until(() => issueRow(p), (o) => o !== null)
  check(`${tag} issue: "/search issue" lists issue: with its example`, ops === 'issue:SPL-7', { example: ops })
  await issueRow(p, true)
  const op = await until(() => value(p), (v) => v === '/search issue:')
  check(`${tag} issue: a pick inserts the operator`, op === '/search issue:', { value: op })
  await p.keyboard.type('SPL-7')
  const key = await until(async () => ({ value: await value(p), offered: await options(p) }), (v) => v.value === '/search issue:SPL-7' && v.offered.length === 0)
  check(`${tag} issue: a typed key is offered nothing`, key.value === '/search issue:SPL-7' && key.offered.length === 0, key)

  await typeIn(p, '/search is:')
  const closed = await until(() => options(p), (o) => o.length > 0)
  check(`${tag} control: is: keeps its own values, no tag slug`, closed.length > 0 && !closed.some((o) => o.startsWith('tag:')), closed)
  check(`${tag} no page error`, errors.length === 0, errors)
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/omnibox-tag-values-${tag}.png` })
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  console.log('-- 1440x900')
  await run(browser, '1440', { width: 1440, height: 900 })
  console.log('-- 390x844 phone')
  await run(browser, '390', { width: 390, height: 844, isMobile: true, hasTouch: true })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `omnibox-tag-values: ${failed} FAILED` : `omnibox-tag-values: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
