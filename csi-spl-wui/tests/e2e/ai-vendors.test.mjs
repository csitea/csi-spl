// Workspace settings -> AI vendors (spec 192 section 8, row L6; build plan
// v1.0 section 3.7), proved in a REAL browser against the mock bundle
// (utils/vendor-logins.mjs plays GET/POST /v1/vendor-logins on the mock
// roster's boxes; the B11 relay mock, utils/signin-relay.mjs, plays the
// sign-in; its switch is spool.mock.signin_relay_kinds).
//
// The row's three red controls (spec 192 row L6):
//   1. a member without vendor_logins.manage is shown the section -> step 8
//      goes red (no nav entry, the URL shows one line and no card);
//   2. a no_relay row rendered with a Log in button -> step 3 goes red (grok
//      on box-a: "sign in at the terminal", no Log in / Renew, Log out stays);
//   3. the pasted code left in any input, the page text, the Pinia store,
//      localStorage or sessionStorage after the send -> step 5 goes red.
// The notice of spec 159 4.3 (whose subscription, who uses it, who can read its
// files on a shared box) stands above every sign-in button and nowhere else ->
// steps 2b and 3c..3e; drop av-sub-notice from components/AiVendorCard.vue and
// 3c..3e go red, drop its v-if and 2b and 3e do.
// Also: the five cards in order with mistral and qwen linking to Agent keys,
// a switched-off vendor with no button, each box's word (done, offline,
// re-join needed, copied from), the label name refusing an @, the Log out
// confirm naming the boxes and the running seats, the audit, and Agent keys
// linking here.
//
// Plant the defect and watch it go red: drop 'ai-vendors' from MOCK_GATED in
// utils/tenant-settings-nav.ts (step 8), drop `!props.row.noRelay` from
// canLogin in components/AiVendorBoxRow.vue (step 3), or keep the code in
// localStorage in SigninRelayPanel.vue's send (step 5c). Each was seen red,
// then green, on a generated mock bundle (the commit body has the lines).
//
// Run:
//   pnpm run test:e2e ai-vendors
//   BASE_URL=<generated bundle> pnpm run test:e2e ai-vendors
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CODE = 'relay-input-0000-fake'

const results = []
const ok = (name, pass, ev) => {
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
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: { width: 1400, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const text = (p, sel) => p.$eval(sel, (e) => e.textContent.trim()).catch(() => '')
const attrs = (p, sel, a) => p.$$eval(sel, (els, a) => els.map((e) => e.getAttribute(a)), a)
const card = (kind) => `[data-test=av-card][data-kind=${kind}]`
const row = (kind, box) => `${card(kind)} [data-test=av-row][data-box=${box}]`
const word = (p, kind, box) => p.$eval(row(kind, box), (e) => e.dataset.word).catch(() => '')

/* hub permissions (csi-spl-api internal/rbac Defaults; vendor_logins.manage is rdb L1's) */
const BIZ = { role: 'biz_owner', permissions: ['members.invite', 'members.roles', 'tenant.settings', 'keys.manage', 'audit.read', 'vendor_keys.manage', 'vendor_logins.manage'] }
const NO_VL = { role: 'biz_owner', permissions: BIZ.permissions.filter((x) => x !== 'vendor_logins.manage') }
const DEV = { role: 'developer', permissions: ['topics.read', 'notes.send', 'agents.command', 'channels.manage', 'docs.read', 'docs.write'] }

/* every place in the browser the pasted code could still sit after the send */
const traces = (p, code) => p.evaluate((code) => {
  const where = []
  const scan = (name, s) => { if (String(s).includes(code)) where.push(name) }
  for (const el of document.querySelectorAll('input, textarea')) scan('input:' + (el.dataset.test || el.name || el.type), el.value)
  scan('page text', document.body.innerText)
  for (let i = 0; i < localStorage.length; i++) scan('localStorage:' + localStorage.key(i), localStorage.getItem(localStorage.key(i)))
  for (let i = 0; i < sessionStorage.length; i++) scan('sessionStorage:' + sessionStorage.key(i), sessionStorage.getItem(sessionStorage.key(i)))
  const pinia = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia
  try { scan('pinia', JSON.stringify(pinia?.state?.value ?? {})) } catch { where.push('pinia unreadable') }
  return { where, pinia: Boolean(pinia) }
}, code)

async function open(p, base, me) {
  await p.evaluate((me) => localStorage.setItem('spool.mock.me', JSON.stringify(me)), me)
  await p.goto(base + '/tenant-settings/ai-vendors', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=av-card], [data-test=av-forbidden]', { timeout: 15000 }).catch(() => null)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  const leaks = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  p.on('request', (r) => { if (r.url().includes(CODE) || (r.postData() || '').includes(CODE)) leaks.push(r.url()) })
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Owner', email: 'owner@example.com', t: 'mock' }))
    localStorage.removeItem('spool.mock.signin_relay_kinds')
  })

  // 1. a biz_owner with vendor_logins.manage: the entry after Vendor split, five cards
  await open(p, server.base, BIZ)
  const nav = await attrs(p, '[data-test=tenant-settings-nav] a', 'data-test')
  const at = nav.indexOf('tenant-settings-nav-ai-vendors')
  ok('1 AI vendors is in the nav, right after Vendor split', at > 0 && nav[at - 1] === 'tenant-settings-nav-split', nav)
  const kinds = await attrs(p, '[data-test=av-card]', 'data-kind')
  ok('1b five cards: claude, grok, agy, mistral, qwen', kinds.join() === 'claude,grok,agy,mistral,qwen', kinds)
  const keyLinks = await attrs(p, '[data-test=av-agent-keys-link]', 'href')
  ok('1c mistral and qwen link to Agent keys [Q-5 B]', keyLinks.length === 2 && keyLinks.every((h) => h.endsWith('/tenant-settings/agent-keys')), keyLinks)

  // 2. every switch off (as the hub ships it): "not switched on", no button
  const offButtons = await p.$$eval(`${card('claude')} button`, (b) => b.length)
  ok('2 switch off: claude says not switched on and has no button', Boolean(await p.$(`${card('claude')} [data-test=av-switch-off]`)) && offButtons === 0, { offButtons })

  ok('2b no sign-in offered, only API keys: no subscription notice', !(await p.$('[data-test=av-sub-notice]')))

  // 3. switch on: grok on box-a cannot be relayed -> no Log in / Renew there; Log out stays
  await p.evaluate(() => localStorage.setItem('spool.mock.signin_relay_kinds', 'claude,grok'))
  await open(p, server.base, BIZ)
  const nr = row('grok', 'box-a')
  ok('3 a no_relay row says sign in at the terminal and offers no Log in, Switch account or Renew',
    Boolean(await p.$(`${nr} [data-test=av-no-relay]`)) && !(await p.$(`${nr} [data-test=av-login]`)) && !(await p.$(`${nr} [data-test=av-renew]`)) &&
    (await p.$eval(nr, (e) => e.dataset.noRelay).catch(() => '')) === '1')
  ok('3b the same vendor on a box it can drive offers Log in', Boolean(await p.$(`${row('grok', 'box-desk')} [data-test=av-login]`)))

  // the sign-in buttons of a card, and whether its notice comes before the first
  const notices = () => p.$$eval('[data-test=av-card]', (cards) => cards.map((c) => {
    const n = c.querySelector('[data-test=av-sub-notice]')
    const b = c.querySelector('[data-test=av-login-all], [data-test=av-login], [data-test=av-renew]')
    return { kind: c.dataset.kind, signIn: Boolean(b), notice: Boolean(n), seen: Boolean(n && n.getClientRects().length && n.innerText.trim()),
      before: Boolean(n && b && n.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING), wide: Boolean(n && n.scrollWidth > n.clientWidth) }
  }))
  const shown = await notices()
  ok('3c claude and grok: the subscription notice is visible before the first sign-in button',
    ['claude', 'grok'].every((k) => shown.some((c) => c.kind === k && c.signIn && c.seen && c.before)), shown)
  const phone = []
  for (const lang of ['', '/he', '/el']) {
    await p.setViewport({ width: 360, height: 800 })
    await p.goto(server.base + lang + '/tenant-settings/ai-vendors', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await p.waitForSelector('[data-test=av-card]', { timeout: 15000 })
    const c = (await notices()).find((x) => x.kind === 'claude')
    phone.push({ lang, dir: await p.evaluate(() => document.documentElement.dir), ok: c.seen && c.before && !c.wide,
      scroll: await p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth) })
  }
  ok('3d at 360 px it fits, in English, Hebrew (right to left) and Greek', phone.every((x) => x.ok && !x.scroll) && phone[1].dir === 'rtl', phone)
  await p.setViewport({ width: 1400, height: 900 })
  await open(p, server.base, BIZ)
  ok('3e a card with no sign-in button (agy off, mistral, qwen) has no notice', shown.every((c) => c.signIn === c.notice) && shown.filter((c) => !c.notice).length === 3, shown)

  // 4. claude's rows: signed in here with its label and weekly %, offline, re-join needed, not signed in
  const words = ['box-a', 'box-desk', 'box-b', 'box-x'].map((b) => b)
  const got = []
  for (const b of words) got.push(await word(p, 'claude', b))
  ok('4 claude per box: done, none, offline, rejoin_needed', got.join() === 'done,none,offline,rejoin_needed', got)
  const facts = await text(p, `${row('claude', 'box-a')} [data-test=av-facts]`)
  ok('4b box-a: signed in here, the label, plan and weekly use', (await text(p, `${row('claude', 'box-a')} [data-test=av-source]`)).length > 0 &&
    (await text(p, `${row('claude', 'box-a')} [data-test=av-account]`)) === 'acct-0a1b2c3d' && facts.includes('42'), { facts })

  // 5. Log in on every box: the vendor's link, the code once, cleared; box-desk gets the copy
  await p.click(`${card('claude')} [data-test=av-login-all]`)
  await p.waitForSelector(`${card('claude')} [data-test=sr-link]`, { visible: true, timeout: 8000 }).catch(() => null)
  const href = await p.$eval(`${card('claude')} [data-test=sr-link]`, (a) => a.getAttribute('href')).catch(() => '')
  const codeType = await p.$eval('[data-test=sr-code]', (e) => e.type).catch(() => '')
  ok('5 Log in: the vendor link (https only) and a password field for the code', href.startsWith('https://') && codeType === 'password', { href, codeType })
  await p.type('[data-test=sr-code]', CODE).catch(() => null)
  await p.click('[data-test=sr-send]').catch(() => null)
  await p.waitForFunction(() => document.querySelector('[data-test=av-card][data-kind=claude] [data-test=av-row][data-box=box-desk]')?.dataset.word === 'done', { timeout: 10000 }).catch(() => null)
  const copied = await text(p, `${row('claude', 'box-desk')} [data-test=av-source]`)
  ok('5b signed in: box-desk has the login, copied from box-a', (await word(p, 'claude', 'box-desk')) === 'done' && copied.includes('box-a'), { copied })
  const after = await traces(p, CODE)
  ok('5c the code is nowhere in the browser after the send (input, page, Pinia, storage)', after.where.length === 0 && after.pinia, after)
  ok('5d no request the page made carries the code', leaks.length === 0, leaks)

  // 6. the label name: an @ is refused, a plain name is kept
  const lbl = `${row('claude', 'box-a')} [data-test=av-label]`
  await p.type(`${lbl} [data-test=av-label-input]`, 'x@example.com')
  await p.click(`${lbl} [data-test=av-label-save]`)
  ok('6 an email-shaped label name is refused', Boolean(await p.$(`${lbl} [data-test=av-label-error]`)))
  await p.$eval(`${lbl} [data-test=av-label-input]`, (e) => { e.value = ''; e.dispatchEvent(new Event('input')) })
  await p.type(`${lbl} [data-test=av-label-input]`, 'Team A')
  await p.click(`${lbl} [data-test=av-label-save]`)
  await p.waitForFunction((s) => !document.querySelector(s + ' [data-test=av-label-error]'), { timeout: 5000 }, lbl).catch(() => null)
  ok('6b a plain name is kept', (await p.$eval(`${lbl} [data-test=av-label-input]`, (e) => e.value).catch(() => '')) === 'Team A' && !(await p.$(`${lbl} [data-test=av-label-error]`)))

  // 7. Log out on every box asks first, naming the boxes and the running seats
  await p.click(`${card('claude')} [data-test=av-logout-all]`)
  await p.waitForSelector('[data-testid=av-confirm-confirm]', { visible: true, timeout: 5000 }).catch(() => null)
  const boxesLine = await text(p, '[data-test=av-confirm-boxes]')
  const seatsLine = await text(p, '[data-test=av-confirm-seats]')
  ok('7 the confirm names the boxes and the running claude seat', boxesLine.includes('box-a') && seatsLine.includes('CLE-07@box-a'), { boxesLine, seatsLine })
  await p.click('[data-testid=av-confirm-confirm]').catch(() => null)
  await p.waitForFunction(() => document.querySelector('[data-test=av-card][data-kind=claude] [data-test=av-row][data-box=box-a]')?.dataset.word === 'none', { timeout: 8000 }).catch(() => null)
  ok('7b logged out: box-a reads not signed in', (await word(p, 'claude', 'box-a')) === 'none')
  const ops = await attrs(p, '[data-test=av-audit-row]', 'data-op')
  ok('7c the audit lists the log in, the copy and the log out', ['login', 'copy', 'logout'].every((o) => ops.includes(o)), ops)

  // 9. Agent keys links here for sign-ins, and no longer runs its own relay
  await p.goto(server.base + '/tenant-settings/agent-keys', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=vk-row]', { visible: true, timeout: 15000 }).catch(() => null)
  const vkLinks = await attrs(p, '[data-test=vk-ai-vendors-link]', 'href')
  ok('9 Agent keys links to AI vendors for claude, grok and agy, with no relay panel', vkLinks.length === 3 &&
    vkLinks.every((h) => h.endsWith('/tenant-settings/ai-vendors')) && !(await p.$('[data-test=sr]')), vkLinks)

  // 8. without vendor_logins.manage: no entry; the URL shows one line and no card
  for (const [who, me] of [['a developer', DEV], ['a biz_owner without vendor_logins.manage', NO_VL]]) {
    await open(p, server.base, me)
    const n = await attrs(p, '[data-test=tenant-settings-nav] a', 'data-test')
    ok(`8 ${who} does not see AI vendors: no entry, no card, one line`, !n.includes('tenant-settings-nav-ai-vendors') &&
      !(await p.$('[data-test=av-card]')) && Boolean(await p.$('[data-test=av-forbidden]')), n)
  }
  await p.evaluate(() => { localStorage.removeItem('spool.mock.me'); localStorage.removeItem('spool.mock.signin_relay_kinds') })

  ok('10 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nai-vendors: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
