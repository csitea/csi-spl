// Spec 196 row T5b (SPL-6959; owner HUM-10, t1 ec5e6237: "one should be able
// to list topics having the same tag from the topic-tags listing , which are
// not in the same channel"). /tag/<slug> lists the channel topics carrying
// the tag from every channel; /tag/<a>,<b> those carrying EVERY tag (AND,
// form 115fd5b2 #4B). The filter bar: removable active-tag chips, a
// "+ Filter tag" combobox, Clear all from 2 tags on. Each card names its
// channel (a pill) and carries its tags as read-only chips (no +, #3A).
//
// Mock seed (spool.mock.topic-tags): billing on aaaa (#lobby), bbbb (#lobby)
// and ffff (#alerts); q4-plan on aaaa and bbbb; zeta on aaaa.
//
// Checks, at 1440 px and 390 px (a phone):
//   single     /tag/billing: 3 cards from #lobby AND #alerts, each with its
//              channel pill; header #billing; one active chip, no Clear all
//   chips      a card shows its tags read-only (no + on the card); a chip
//              opens /tag/<slug> and not the topic; the pill opens the
//              topic in its channel (/channel/<ch>?topic=<task>)
//   combobox   the "+ Filter tag" options are the other tags; ArrowDown +
//              Enter adds one (/tag/billing,q4-plan: 2 cards, AND)
//   live       a topic_tags frame that takes q4-plan off bbbb drops its card
//              at once (red control: some() for every() in hasEveryTag ->
//              FAILS); a frame keeping every tag keeps the card
//   remove     an active chip's x leaves the other tags
//   empty      /tag/billing,nope: the multi-tag empty line
//   clear      Clear all leaves the filter for a channel or the lobby
//   phone      a 1rem (>= 16 px) filter input, 44 px chip x; Back 3 -> 2 (/tag/a,b kept)
//              -> 1 (the Topic tags list)
//
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tags-page.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const F = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
const TAGS = { [A]: ['billing', 'q4-plan', 'zeta'], [B]: ['billing', 'q4-plan'], [F]: ['billing'] }
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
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

const path = (p) => p.evaluate(() => decodeURIComponent(location.pathname))
const full = (p) => p.evaluate(() => decodeURIComponent(location.pathname + location.search))
const level = (p) => p.evaluate(() => Number(document.querySelector('.spool-shell')?.getAttribute('data-mobile-level') || 0))
const seen = (p, sel) => p.evaluate((sel) => [...document.querySelectorAll(sel)].some((el) => {
  const r = el.getBoundingClientRect()
  return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'
}), sel)
/* the cards of the list: each one's task, its channel pill and its tag chips */
const cards = (p) => p.$$eval('.feed-col .live-rows [data-key]', (els) => els.map((el) => ({
  task: el.querySelector('[data-testid=topic-channel-pill]')?.getAttribute('href')?.split('topic=')[1] || '',
  channel: el.querySelector('[data-testid=topic-channel-pill]')?.dataset.channel || '',
  tags: [...el.querySelectorAll('[data-testid=topic-tag-chip]')].map((c) => c.dataset.tag),
})))
const tasks = async (p) => (await cards(p)).map((c) => c.task).sort()
const active = (p) => p.$$eval('[data-testid=active-tag-chip]', (els) => els.map((el) => el.dataset.tag))
const title = (p) => p.$eval('[data-test=feed-header] h2', (el) => el.textContent.trim()).catch(() => '')
const push = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
/* a click on the shown one of `sel` (a phone at level 3 holds a hidden chevron too) */
const tap = (p, sel) => p.evaluate((q) => {
  const el = [...document.querySelectorAll(q)].find((x) => x.getBoundingClientRect().width > 0)
  if (!el) return false
  el.click()
  return true
}, sel)
/** the frame live.onTopic hands the tag store (spec 196 2.6) */
const frame = (p, f) => p.evaluate((f) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic-tags').onFrame(f), f)

async function open(browser, width, height, to) {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((tags, member) => {
    try {
      localStorage.setItem('spool.mock.topic-tags', JSON.stringify(tags))
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.was-signed-in', '1')
    } catch { /* no storage: the checks fail */ }
  }, TAGS, MEMBER)
  await p.goto(server.base + to, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: STEP }).catch(() => null)
  return p
}

async function single(p, w) {
  const got = await until(() => tasks(p), (t) => t.length === 3)
  check(`${w}: /tag/billing lists the 3 billing topics`, got.join() === [A, B, F].sort().join(), got)
  const ch = (await cards(p)).map((c) => c.channel).sort()
  check(`${w}: ... from two channels, each card with its channel pill`, ch.join() === 'alerts,lobby,lobby', ch)
  check(`${w}: the header names the tag`, (await title(p)) === '#billing', await title(p))
  check(`${w}: one active chip, no Clear all`, (await active(p)).join() === 'billing' && !(await seen(p, '[data-testid=tag-filter-clear]')))
  const a = (await cards(p)).find((c) => c.task === A)
  check(`${w}: a card carries its tags as chips`, a?.tags.join() === 'billing,q4-plan,zeta', a)
  check(`${w}: no + on a card (tags are edited in the topic, #3A)`, !(await seen(p, '.live-rows [data-testid=topic-tag-add-btn]')))
}

async function chipsAndPill(p) {
  await p.click(`.live-rows [data-key] [data-testid=topic-tag-chip][data-tag=zeta]`)
  check('a card chip opens /tag/zeta, not the topic', (await until(() => full(p), (v) => v === '/tag/zeta')) === '/tag/zeta', await full(p))
  await until(() => tasks(p), (t) => t.length === 1)
  await tap(p, '.live-rows [data-testid=topic-channel-pill]')
  check('the pill opens the topic in its channel', (await until(() => full(p), (v) => v.startsWith('/channel/'))) === `/channel/lobby?topic=${A}`, await full(p))
}

async function comboAndLive(p) {
  await push(p, '/tag/billing')
  await until(() => tasks(p), (t) => t.length === 3)
  await p.focus('[data-testid=tag-filter-add]')
  const opts = await until(() => p.$$eval('[data-testid=tag-filter-option]', (els) => els.map((el) => el.dataset.tag)), (o) => o.length === 2)
  check('+ Filter tag offers the other tags, most used first', opts.join() === 'q4-plan,zeta', opts)
  check('... as a combobox', (await p.$eval('[data-testid=tag-filter-add]', (el) => [el.getAttribute('role'), el.getAttribute('aria-expanded')].join())) === 'combobox,true')
  await p.keyboard.press('ArrowDown')
  await p.keyboard.press('ArrowUp')
  await p.keyboard.press('Enter')
  check('Enter adds q4-plan: /tag/billing,q4-plan', (await until(() => path(p), (v) => v === '/tag/billing,q4-plan')) === '/tag/billing,q4-plan', await path(p))
  const and = await until(() => tasks(p), (t) => t.length === 2)
  check('AND: only the topics with both tags', and.join() === [A, B].sort().join(), and)
  check('the header names both tags', (await title(p)) === '#billing + #q4-plan', await title(p))
  check('Clear all shows from 2 tags on', await seen(p, '[data-testid=tag-filter-clear]'))
  await frame(p, { type: 'topic_tags', task_id: A, tags: ['billing', 'q4-plan', 'zeta', 'new'], added: 'new' })
  await frame(p, { type: 'topic_tags', task_id: B, tags: ['billing'], removed: 'q4-plan' })
  const live = await until(() => tasks(p), (t) => t.length === 1)
  check('live: the topic that lost q4-plan leaves the list at once; the other stays', live.join() === A, live)
  await frame(p, { type: 'topic_tags', task_id: B, tags: ['billing', 'q4-plan'], added: 'q4-plan' })
  await until(() => tasks(p), (t) => t.length === 2)
}

async function removeEmptyClear(p) {
  await p.click('[data-testid=active-tag-chip][data-tag=q4-plan] [data-testid=active-tag-remove]')
  check('an active chip x keeps the other tag', (await until(() => path(p), (v) => v === '/tag/billing')) === '/tag/billing', await path(p))
  await push(p, '/tag/billing,nope')
  const empty = await until(() => p.$eval('[data-testid=tag-page-empty]', (el) => el.textContent.trim()).catch(() => ''), (v) => v.length > 0)
  check('no topic with every tag: the multi-tag empty line', empty.includes('#billing + #nope') && (await tasks(p)).length === 0, empty)
  await push(p, '/tag/billing,q4-plan')
  await until(() => tasks(p), (t) => t.length === 2)
  await p.click('[data-testid=tag-filter-clear]')
  const left = await until(() => path(p), (v) => !v.startsWith('/tag'))
  check('Clear all leaves the filter for a channel or the lobby', /^\/(channel\/[^/]+|lobby)$/.test(left), left)
}

async function phone(browser) {
  const p = await open(browser, 390, 844, '/')
  await p.waitForSelector('[data-testid=channels-subtab-tags]', { visible: true, timeout: STEP }).catch(() => null)
  await p.tap('[data-testid=channels-subtab-tags]')
  await p.waitForSelector('#channels-subpanel-tags a.nav-item[data-tag=billing]', { visible: true, timeout: STEP }).catch(() => null)
  await p.tap('#channels-subpanel-tags a.nav-item[data-tag=billing]')
  check('390: a tag row opens /tag/billing at level 2', (await until(() => path(p), (v) => v === '/tag/billing')) === '/tag/billing' && (await until(() => level(p), (l) => l === 2)) === 2)
  await single(p, '390')
  const box = await p.$eval('[data-testid=tag-filter-add]', (el) => [getComputedStyle(el).fontSize, getComputedStyle(document.documentElement).fontSize])
  check('390: the filter input is 1rem and at least 16 px (no iOS zoom)', box[0] === box[1] && parseFloat(box[0]) >= 16, box)
  const x = await p.$eval('[data-testid=active-tag-remove]', (el) => { const r = el.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)] })
  check('390: a chip x is a 44 px target', x[0] >= 44 && x[1] >= 44, x)
  await p.tap('[data-testid=tag-filter-add]')
  await until(() => p.$$eval('[data-testid=tag-filter-option]', (els) => els.length), (n) => n === 2)
  await p.tap('[data-testid=tag-filter-option][data-tag=q4-plan]')
  await until(() => tasks(p), (t) => t.length === 2)
  check('390: the combobox adds q4-plan', (await path(p)) === '/tag/billing,q4-plan', await path(p))
  await p.tap(`.live-rows [data-key="22222222-2222-4222-8222-222222222222"] .card-body`)
  check('390: a card opens its topic at level 3', (await until(() => level(p), (l) => l === 3)) === 3, await full(p))
  await tap(p, '[data-testid=mobile-back]')
  const two = await until(() => full(p), (v) => v === '/tag/billing,q4-plan')
  check('390: Back 3 -> 2 keeps /tag/billing,q4-plan', two === '/tag/billing,q4-plan' && (await until(() => level(p), (l) => l === 2)) === 2, [two, await level(p)])
  await tap(p, '[data-testid=mobile-back]')
  const one = await until(() => level(p), (l) => l === 1)
  check('390: Back 2 -> 1 shows the Topic tags list', one === 1 && (await until(() => seen(p, '#channels-subpanel-tags'), Boolean)), [one, await full(p)])
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-page-390.png` })
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  console.log('-- 1440x900')
  const d = await open(browser, 1440, 900, '/tag/billing')
  await single(d, '1440')
  if (process.env.SHOT_DIR) await d.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-page-1440.png` })
  await chipsAndPill(d)
  await comboAndLive(d)
  await removeEmptyClear(d)
  await d.close()

  console.log('-- 390x844 phone')
  await phone(browser)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `topic-tags-page: ${failed} FAILED` : `topic-tags-page: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
