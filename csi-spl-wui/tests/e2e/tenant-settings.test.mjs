// Tenant settings (SPL-1037, specs/046), proved in a REAL browser. Owner
// 2026-09-28: "the UI should behave similarly to how the personal settings
// work, but the icon should be in the bottom-left corner of the screen on
// desktop" ... "a section for users where the admins and the biz_owners of
// the tenant can CRUD users".
//
// Against the mock bundle (the mock plays an admin, tenant-settings.mjs +
// tenant-users.mjs): the building icon is the bottom-left of the screen; it
// opens /tenant-settings, which is the Settings layout with Members, Agents,
// Channels and General; Members invites, disables and removes; Agents edits
// the responder order; Channels flips a no-fallback flag and archives
// (confirmed); General saves the tenant name. On a phone the list of
// sections is level 2 and a section is level 3. Performance (spec 066 L7)
// renders the mock's canned summary, ranked by p75 with n beside every
// percentile, a 30-day window and a build A / B compare, on desktop and as
// cards on a phone. The non-admin half (no
// entry, hub 403) is tests/unit/tenant-settings.test.mjs plus hub
// TestTenantSettingsForbidden.
//
// Plant the defect and watch it go red (the proof cancels the archive
// confirmation, so the row stays):
//   PROVE_RED=no-archive node tests/e2e/tenant-settings.test.mjs
// (Performance: the compare is skipped, so step 16d goes red)
//   PROVE_RED=no-compare node tests/e2e/tenant-settings.test.mjs
// (Vendor split per kind: qwen 10 in orchestration is saved, so step 8o goes red)
//   PROVE_RED=qwen-secret node tests/e2e/tenant-settings.test.mjs
// (Code reviews: the owner's numbers are never saved, so step 8o3 goes red)
//   PROVE_RED=review-no-save node tests/e2e/tenant-settings.test.mjs
// (Agent takeover: the new order is never saved, so step 8s goes red)
//   PROVE_RED=takeover-no-save node tests/e2e/tenant-settings.test.mjs
// (Join tokens: the biz_owner mock is not set, so step 17 goes red)
//   PROVE_RED=biz-sees-join node tests/e2e/tenant-settings.test.mjs
// (Agent caps: the mock workspace has no caps set, so step 17b goes red)
//   PROVE_RED=caps-unset node tests/e2e/tenant-settings.test.mjs
// (Embed admin: the non-owner mock is not set, so step 18g goes red)
//   PROVE_RED=embed-non-owner node tests/e2e/tenant-settings.test.mjs
// (Members on a phone: the inner list is a scroller again, so 14c and 14d go red)
//   PROVE_RED=nested-scroller node tests/e2e/tenant-settings.test.mjs
//
// Run:
//   pnpm run test:e2e tenant-settings
//   BASE_URL=<generated bundle> pnpm run test:e2e tenant-settings
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { AGENT_SPLIT_KINDS, splitKindRule, splitMainOf } from '../../src/utils/tenant-settings.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

// cnfSplitKinds - env.box.agent_split_by_kind of csi-spl-cnf all.env.yaml
// as { kind: { weights: { <every vendor>: n }, backup } }; a vendor left
// out of a row is 0 (cnf's rule). The rows are one-line flow maps; a cnf
// that no longer parses throws, never falls back to a copy.
function cnfSplitKinds() {
  const file = new URL('../../../csi-spl-cnf/csi-spl/all.env.yaml', import.meta.url)
  const lines = readFileSync(file, 'utf8').split('\n')
  const at = lines.findIndex((l) => /^\s+agent_split_by_kind:\s*$/.test(l))
  if (at < 0) throw new Error(`no agent_split_by_kind in ${file.pathname}`)
  const indent = lines[at].search(/\S/)
  const kinds = {}
  for (const l of lines.slice(at + 1)) {
    if (/^\s*(#.*)?$/.test(l)) continue
    if (l.search(/\S/) <= indent) break
    const m = l.match(/^\s+([a-z0-9_]+):\s*\{(.*)\}\s*(#.*)?$/)
    if (!m) throw new Error(`cnf agent_split_by_kind row is not a one-line map: ${l}`)
    const row = Object.fromEntries(m[2].split(',').map((kv) => kv.split(':').map((x) => x.trim())))
    const weights = Object.fromEntries(AGENT_SPLIT_KINDS.map((v) => [v, Number(row[v] ?? 0)]))
    kinds[m[1]] = { weights, backup: row.backup }
  }
  for (const k of ['simple_coding', 'tests', 'orchestration']) if (!kinds[k]) throw new Error(`cnf agent_split_by_kind has no ${k} row`)
  return kinds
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
const path = (p) => new URL(p.url()).pathname

/* spec 061 FR-004: the mock ids are legacy (CLE-01); pin the browser's
   agent-id clock before LEGACY_ID_UNTIL so the run never turns red at it */
const pinAgentIdClock = (p) => p.evaluateOnNewDocument(() => { globalThis.SPOOL_AGENT_ID_NOW = '2026-10-02T12:00:00Z' })

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await pinAgentIdClock(p)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  // specs/054 (CLE-77781): the mock is signed-OUT by default and its /session no
  // longer rides the network. Opt into a signed-in admin (HUM-1 is the mock's
  // admin viewer) exactly as act-as.test.mjs does — set the localStorage session
  // on the real origin, then reload — else the rail and the tenant-settings gear
  // never render and every step below fails at the empty rail.
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => localStorage.setItem('spool.mock.session',
    JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' })))
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })

  // 1. the entry: bottom-left of the screen
  await p.waitForSelector('[data-testid=tenant-settings-open]', { visible: true, timeout: NAV_TIMEOUT })
  const box = await p.$eval('[data-testid=tenant-settings-open]', (e) => {
    const r = e.getBoundingClientRect()
    return { left: r.left, bottom: r.bottom, vw: window.innerWidth, vh: window.innerHeight }
  })
  ok('1 the Tenant settings icon sits in the bottom-left corner', box.left < 80 && box.vh - box.bottom < 80, box)
  await p.click('[data-testid=tenant-settings-open]')
  await p.waitForSelector('[data-test=tenant-settings-nav]', { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => location.pathname.endsWith('/tenant-settings/members'), { timeout: 10000 }).catch(() => null)
  ok('2 it opens the first section, Members', path(p).endsWith('/tenant-settings/members'), path(p))
  const nav = await attrs(p, '[data-test=tenant-settings-nav] a', 'data-test')
  ok('3 the Settings layout lists Members, Agents, Vendor split, AI vendors, Token limits, Agent keys, Agent takeover, Channels, General, Posts, Hours, Performance, Scheduled tasks (spec 187 S8, SPL-9190)', nav.join() === 'tenant-settings-nav-members,tenant-settings-nav-agents,tenant-settings-nav-split,tenant-settings-nav-ai-vendors,tenant-settings-nav-vendor-limits,tenant-settings-nav-agent-keys,tenant-settings-nav-takeover,tenant-settings-nav-channels,tenant-settings-nav-general,tenant-settings-nav-posts,tenant-settings-nav-hours,tenant-settings-nav-performance,tenant-settings-nav-scheduled-tasks', nav)

  // 2. Members: the users list and edit pane, embedded
  await p.waitForSelector('[data-test=tenant-settings-members] [data-test=users-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-members] [data-test=users-invite-open]')
  await p.type('[data-test=users-invite-email]', 'ts-invitee@example.com')
  await p.select('[data-test=users-invite-role]', 'tester')
  await p.click('[data-test=users-invite-send]')
  await p.waitForSelector('[data-test=users-row][data-key="i:ts-invitee@example.com"]', { visible: true, timeout: 5000 }).catch(() => null)
  ok('4 Members invites', Boolean(await p.$('[data-test=users-row][data-key="i:ts-invitee@example.com"]')))
  // CLE-77780: a pending invite offers "Send the invite email" until it has been
  // mailed, then "Resend" — the mock's pending invite is unmailed, so it shows
  // Send. Accept either so the check follows the invite's mailed state.
  ok('4b a pending invite offers Send / Resend', Boolean(await p.$('[data-test=users-pane-send-mail], [data-test=users-pane-resend]')))
  await p.click('[data-test=users-row][data-key="m:HUM-3"]')
  await p.waitForSelector('[data-test=users-pane-suspend]', { visible: true, timeout: 5000 })
  await p.click('[data-test=users-pane-suspend]')
  await p.waitForSelector('[data-test=users-row][data-key="m:HUM-3"] [data-test=users-row-suspended]', { timeout: 5000 }).catch(() => null)
  ok('5 Members disables a member in this tenant', Boolean(await p.$('[data-test=users-row][data-key="m:HUM-3"] [data-test=users-row-suspended]')))
  ok('5b the member pane shows last seen', Boolean(await p.$('[data-test=users-pane-last-seen]')))
  await p.click('[data-test=users-pane-remove]')
  await p.waitForSelector('[data-test=users-confirm-ok]', { visible: true, timeout: 5000 })
  await p.click('[data-test=users-confirm-ok]')
  await sleep(500)
  ok('6 Members removes (after the confirmation)', !(await attrs(p, '[data-test=users-row]', 'data-key')).includes('m:HUM-3'))

  // 3. Agents: seated agents + the responder list
  await p.click('[data-test=tenant-settings-nav-agents]')
  await p.waitForSelector('[data-test=tenant-agent-row]', { visible: true, timeout: 10000 })
  const agents = await attrs(p, '[data-test=tenant-agent-row]', 'data-agent')
  ok('7 Agents lists the seated agents, box-wui humans excluded', agents.includes('CLE-07') && !agents.some((a) => a.startsWith('HUM-')), agents)
  await p.type('[data-test=tenant-responder-input]', 'grk-03')
  await p.click('[data-test=tenant-responder-add]')
  await p.click('[data-test=tenant-responder-row][data-agent="GRK-03"] [data-test=tenant-responder-up]')
  await p.click('[data-test=tenant-responders-save]')
  await p.waitForSelector('[data-test=tenant-responders-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  const order = await attrs(p, '[data-test=tenant-responder-row]', 'data-agent')
  ok('8 Agents adds a responder, moves it up and saves', order.join() === 'GRK-03,CLE-01', order)

  // 3a. Join tokens (spec 073 4.6, 108 T010): the mock plays an admin (me()
  // null = unrestricted), so the panel shows. Mint, copy, close (the token
  // leaves the page), revoke the open token, revoke one seat after a confirm
  // naming the box. The biz_owner half is step 17 below.
  await p.waitForSelector('[data-test=join-tokens]', { visible: true, timeout: 10000 }).catch(() => null)
  ok('8g Agents shows the join-token controls to an admin', Boolean(await p.$('[data-test=join-token-new]')))
  await p.click('[data-test=join-token-new]')
  await p.waitForSelector('[data-test=join-token-label]', { visible: true, timeout: 5000 })
  await p.type('[data-test=join-token-label]', 'e2e laptop')
  await p.click('[data-test=join-token-mint]')
  await p.waitForSelector('[data-test=join-token-line]', { visible: true, timeout: 5000 }).catch(() => null)
  const line = await text(p, '[data-test=join-token-line]')
  const count = await text(p, '[data-test=join-token-countdown]')
  ok('8h mint shows the join line once, with a countdown', /^curl -fsSL \S+\/agent-install\.sh \| SPOOL_JOIN_TOKEN='spj1\.\S+' bash -s -- --hub \S+$/.test(line) && /[0-9]:[0-9]{2}/.test(count), { line, count })
  await p.click('[data-test=join-token-copy]')
  await p.waitForSelector('[data-test=join-token-copied]', { visible: true, timeout: 5000 }).catch(() => null)
  ok('8i copy confirms', Boolean(await p.$('[data-test=join-token-copied]')), await text(p, '[data-test=join-token-copied]'))
  await p.click('[data-test=join-token-close]')
  await sleep(200)
  const leaked = await p.evaluate(() => document.body.innerText.includes('spj1.'))
  const rowState = await attrs(p, '[data-test=join-token-row]', 'data-state')
  ok('8j close drops the token; the open list shows it, never its value', !leaked && rowState.join() === 'open', { leaked, rowState })
  await p.click('[data-test=join-token-row] [data-test=join-token-revoke]')
  await p.waitForSelector('[data-test=join-token-row][data-state=revoked]', { timeout: 5000 }).catch(() => null)
  ok('8k Revoke marks the token revoked', (await attrs(p, '[data-test=join-token-row]', 'data-state')).join() === 'revoked')
  const seatBox = (await attrs(p, '[data-test=join-seat-row]', 'data-box'))[0] || ''
  await p.click(`[data-test=join-seat-row][data-box="${seatBox}"] [data-test=join-seat-revoke]`)
  const confirmText = await text(p, `[data-test=join-seat-row][data-box="${seatBox}"] [data-test=join-seat-confirm-text]`)
  await p.click(`[data-test=join-seat-row][data-box="${seatBox}"] [data-test=join-seat-confirm]`)
  await p.waitForFunction((b) => !document.querySelector(`[data-test=join-seat-row][data-box="${b}"]`), { timeout: 5000 }, seatBox).catch(() => null)
  const seatsLeft = await attrs(p, '[data-test=join-seat-row]', 'data-box')
  ok('8l Revoke seat asks first, naming the box, then drops it', Boolean(seatBox) && confirmText.includes(seatBox) && !seatsLeft.includes(seatBox), { seatBox, confirmText, seatsLeft })

  // 3b. Vendor split: five numbers (spec 110), a live sum, the guideline note
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector('[data-test=tenant-split-note]', { visible: true, timeout: 10000 })
  const note = await text(p, '[data-test=tenant-split-note]')
  const sum0 = await text(p, '[data-test=tenant-split-sum]')
  ok('8c Vendor split says it is a guideline and starts at 100', note === 'guideline, not a quota' && sum0.includes('100'), { note, sum0 })
  // SPL-10401: the per-kind split and Code reviews are saved but read by no
  // agent program yet; each section opens with the one line that says so.
  const notUsed = 'Your choices here are saved, and not used by the agents yet.'
  const notUsedOf = async (tag) => {
    await p.waitForSelector(`[data-test=${tag}-not-used]`, { visible: true, timeout: 10000 }).catch(() => null)
    return text(p, `[data-test=${tag}-not-used]`)
  }
  const nuSplit = { kinds: await notUsedOf('split-kinds'), reviews: await notUsedOf('split-reviews') }
  ok('8c1 per-kind split and Code reviews each say they are not used yet (SPL-10401)', nuSplit.kinds === notUsed && nuSplit.reviews === notUsed, nuSplit)
  const setNum = async (sel, value) => {
    await p.$eval(sel, (el, v) => {
      el.value = v
      el.dispatchEvent(new Event('input', { bubbles: true }))
      el.dispatchEvent(new Event('change', { bubbles: true }))
    }, value)
  }
  await setNum('[data-test=tenant-split-qwen]', '9')
  await sleep(100)
  const off = { sum: await text(p, '[data-test=tenant-split-sum]'), disabled: await p.$eval('[data-test=tenant-split-save]', (el) => el.disabled) }
  ok('8d a sum other than 100 keeps Save off', off.sum.includes('109') && off.disabled === true, off)
  await setNum('[data-test=tenant-split-claude]', '30')
  await setNum('[data-test=tenant-split-qwen]', '10')
  await sleep(100)
  const enabled = await p.$eval('[data-test=tenant-split-save]', (el) => el.disabled)
  ok('8e a sum of 100 enables Save', enabled === false)
  await p.click('[data-test=tenant-split-save]')
  await p.waitForSelector('[data-test=tenant-split-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  const savedSplit = {
    notice: await text(p, '[data-test=tenant-split-notice]'),
    claude: await p.$eval('[data-test=tenant-split-claude]', (el) => el.value),
    qwen: await p.$eval('[data-test=tenant-split-qwen]', (el) => el.value),
  }
  ok('8f Vendor split saves', savedSplit.notice !== '' && savedSplit.claude === '30' && savedSplit.qwen === '10', savedSplit)

  // spec 110 7g (D1): grok's share moves to mistral; sum 99 is the control.
  const splitOf = () => p.$$eval('[data-test^=tenant-split-]', (els) => els.filter((e) => e.tagName === 'INPUT')
    .map((e) => `${e.getAttribute('data-test').slice(13)}=${e.value}`).join(' '))
  await setNum('[data-test=tenant-split-claude]', '25')
  await setNum('[data-test=tenant-split-grok]', '0')
  await setNum('[data-test=tenant-split-mistral]', '54')
  await sleep(100)
  const s99 = { sum: await text(p, '[data-test=tenant-split-sum]'), disabled: await p.$eval('[data-test=tenant-split-save]', (el) => el.disabled) }
  ok('8g CONTROL: mistral 54 sums to 99 and keeps Save off', s99.sum.includes('99') && s99.disabled === true, s99)
  await setNum('[data-test=tenant-split-mistral]', '55')
  await sleep(100)
  await p.click('[data-test=tenant-split-save]')
  await p.waitForFunction(() => document.querySelector('[data-test=tenant-split-save]')?.disabled === true, { timeout: 5000 }).catch(() => null)
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector('[data-test=tenant-split-mistral]', { visible: true, timeout: 10000 })
  await sleep(100)
  const moved = await splitOf()
  ok('8h mistral 55, grok 0 is saved and read back', moved === 'claude=25 grok=0 agy=10 qwen=10 mistral=55 codex=0', moved)

  // SPL-5454 (rdb 0283): Codex is the sixth share, labelled, saved and read
  // back; 16 sums to 101 and keeps Save off (the CONTROL).
  const codexLabel = await p.$eval('[data-test=tenant-split-codex]', (el) => el.closest('label')?.querySelector('span')?.textContent?.trim() ?? '')
  ok('8h2 the flat split has a Codex input', codexLabel === 'Codex', codexLabel)
  await setNum('[data-test=tenant-split-mistral]', '40')
  await setNum('[data-test=tenant-split-codex]', '16')
  await p.waitForFunction(() => document.querySelector('[data-test=tenant-split-sum]')?.textContent?.includes('101'), { timeout: 5000 }).catch(() => null)
  const c101 = { sum: await text(p, '[data-test=tenant-split-sum]'), disabled: await p.$eval('[data-test=tenant-split-save]', (el) => el.disabled) }
  ok('8h3 CONTROL: codex 16 sums to 101 and keeps Save off', c101.sum.includes('101') && c101.disabled === true, c101)
  await setNum('[data-test=tenant-split-codex]', '15')
  await p.waitForFunction(() => document.querySelector('[data-test=tenant-split-save]')?.disabled === false, { timeout: 5000 }).catch(() => null)
  await p.click('[data-test=tenant-split-save]')
  await p.waitForFunction(() => document.querySelector('[data-test=tenant-split-save]')?.disabled === true, { timeout: 5000 }).catch(() => null)
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector('[data-test=tenant-split-codex]', { visible: true, timeout: 10000 })
  await p.waitForFunction(() => document.querySelector('[data-test=tenant-split-codex]')?.value === '15', { timeout: 5000 }).catch(() => null)
  const withCodex = await splitOf()
  ok('8h4 codex 15 is saved and read back', withCodex === 'claude=25 grok=0 agy=10 qwen=10 mistral=40 codex=15', withCodex)
  await p.waitForSelector('[data-test=split-kind-tests-codex]', { visible: true, timeout: 10000 })
  const testsCodex = await p.$eval('[data-test=split-kind-tests-codex]', (el) => el.value)
  ok('8h5 the per-kind table has a Codex column, tests codex 15 (owner msg ea50c4b0)', testsCodex === String(cnfSplitKinds().tests.weights.codex) && testsCodex === '15', testsCodex)
  // SPL-5454: the sixth vendor column clipped Main at 1400 px (c-003 msg
  // 998a5b16). At this viewport every Main cell lies inside the card, and no
  // weight box clips its digits ("100" read "10" when the spin buttons ate it).
  const fit = await p.evaluate(() => {
    const w = document.querySelector('.sk-wrap')
    const wr = w.getBoundingClientRect()
    const mains = [...document.querySelectorAll('[data-test$=-main]')].filter((e) => e.closest('.sk-table'))
    const out = mains.filter((e) => { const r = e.getBoundingClientRect(); return r.left < wr.left - 1 || r.right > wr.right + 1 }).map((e) => e.getAttribute('data-test'))
    const clipped = [...document.querySelectorAll('.sk-table input')].filter((e) => e.scrollWidth > e.clientWidth).map((e) => `${e.getAttribute('data-test')}=${e.value}`)
    return { vw: innerWidth, mains: mains.length, wrapScroll: w.scrollWidth, wrapClient: w.clientWidth, out, clipped }
  })
  ok('8h6 at 1400 px the per-kind table fits its card: Main whole, no clipped weight box', fit.vw === 1400 && fit.mains > 0 &&fit.wrapScroll <= fit.wrapClient && fit.out.length === 0 && fit.clipped.length === 0, fit)

  // spec 115 HUB-1: the split per task kind. The table shows the section 2
  // defaults; agy codes, so agy in a coding kind passes the rules (owner msg
  // dc673043, SPL-4826), and Antigravity may be the backup of Secrets and of
  // Orchestration (owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4,
  // SPL-7604: no red rule, Save on, 8n2), but qwen in orchestration is
  // refused before Save (the data rule; the CONTROL: PROVE_RED=qwen-secret
  // saves it anyway and the mock hub refuses it, 8o red); new weights and
  // the agy backups save and read back after a section change. The
  // expected defaults are read from cnf env.box.agent_split_by_kind, the
  // one source (the mock hub serves DEFAULT_SPLIT_KINDS, so a WUI copy that
  // drifts from cnf reds 8m), never pinned here: two runs (38179635327,
  // 38181865978) went red on literals left behind by a cnf change.
  await p.waitForSelector('[data-test=split-kind-simple_coding-mistral]', { visible: true, timeout: 10000 })
  const kindRow = (k) => p.$$eval(`[data-test^=split-kind-${k}-]`, (els, kk) => els.filter((e) => e.tagName === 'INPUT' || e.tagName === 'SELECT')
    .map((e) => `${e.getAttribute('data-test').slice(12 + kk.length)}=${e.value}`).join(' '), k)
  const splitRowOf = (w, backup) => [...AGENT_SPLIT_KINDS.map((v) => `${v}=${w[v]}`), `backup=${backup}`].join(' ')
  const cnfKinds = cnfSplitKinds()
  const simpleDef = cnfKinds.simple_coding
  const simpleMain = splitMainOf(simpleDef.weights)
  const enLabels = createRequire(import.meta.url)('../../i18n/locales/en.json').tenant_settings
  const kinds0 = { simple: await kindRow('simple_coding'), main: await text(p, '[data-test=split-kind-simple_coding-main]'), i18n: await text(p, '[data-test=split-kind-i18n-main]') }
  ok('8m the per-kind table shows the spec 115 defaults and the main', kinds0.simple === splitRowOf(simpleDef.weights, simpleDef.backup) && kinds0.main === enLabels[`split_${simpleMain}`] && kinds0.i18n === 'Antigravity', kinds0)
  // Antigravity the backup of Secrets and of Orchestration: no red rule, the
  // main still shows, Save is on (the owner's ask, msgs 6bc5e849, b846aec4).
  const orchDef = cnfKinds.orchestration
  const orchMain = splitMainOf(orchDef.weights)
  const secretMain = splitMainOf(cnfKinds.secret.weights)
  await p.select('[data-test=split-kind-secret-backup]', 'agy')
  await p.select('[data-test=split-kind-orchestration-backup]', 'agy')
  await sleep(100)
  const agyB = {
    secret: await text(p, '[data-test=split-kind-secret-main]'),
    orch: await text(p, '[data-test=split-kind-orchestration-main]'),
    code: splitKindRule('secret', cnfKinds.secret.weights, 'agy') + splitKindRule('orchestration', orchDef.weights, 'agy'),
    disabled: await p.$eval('[data-test=split-kinds-save]', (el) => el.disabled),
  }
  ok('8n2 Antigravity as the backup of Secrets and Orchestration shows no rule and leaves Save on', agyB.code === '' && agyB.secret === enLabels[`split_${secretMain}`] && agyB.orch === enLabels[`split_${orchMain}`] && agyB.disabled === false, agyB)
  // qwen 10 taken from the orchestration main: the row still sums to 100, so
  // the one rule it breaks is the data rule (checked on the code too).
  const qwenRow = { ...orchDef.weights, [orchMain]: orchDef.weights[orchMain] - 10, qwen: orchDef.weights.qwen + 10 }
  await setNum(`[data-test=split-kind-orchestration-${orchMain}]`, String(qwenRow[orchMain]))
  await setNum('[data-test=split-kind-orchestration-qwen]', String(qwenRow.qwen))
  await sleep(100)
  const qwen = { code: splitKindRule('orchestration', qwenRow, 'agy'), rule: await text(p, '[data-test=split-kind-orchestration-main]'), disabled: await p.$eval('[data-test=split-kinds-save]', (el) => el.disabled) }
  ok('8n CONTROL: qwen 10 in orchestration names the data rule and keeps Save off', qwen.code === 'secret' && qwen.rule === enLabels.split_rule_secret && qwen.disabled === true, qwen)
  if (RED !== 'qwen-secret') {
    await setNum('[data-test=split-kind-orchestration-qwen]', String(orchDef.weights.qwen))
    await setNum(`[data-test=split-kind-orchestration-${orchMain}]`, String(orchDef.weights[orchMain]))
    await sleep(100)
  }
  if (RED === 'qwen-secret') {
    await p.$eval('[data-test=split-kinds-save]', (el) => { el.disabled = false })
    await p.click('[data-test=split-kinds-save]')
    await sleep(300)
  } else {
    await setNum('[data-test=split-kind-simple_coding-agy]', '0')
    await setNum('[data-test=split-kind-simple_coding-mistral]', '60')
    await setNum('[data-test=split-kind-simple_coding-claude]', '30')
    await setNum('[data-test=split-kind-simple_coding-grok]', '10')
    await setNum('[data-test=split-kind-simple_coding-codex]', '0')
    await sleep(100)
    await p.click('[data-test=split-kinds-save]')
    await p.waitForSelector('[data-test=split-kinds-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  }
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector('[data-test=split-kind-simple_coding-mistral]', { visible: true, timeout: 10000 })
  await sleep(100)
  const kinds1 = { simple: await kindRow('simple_coding'), reset: Boolean(await p.$('[data-test=split-kind-simple_coding-reset]')), tests: await kindRow('tests'), secret: await kindRow('secret'), orch: await kindRow('orchestration') }
  ok('8o new per-kind weights and the agy backups save and read back', kinds1.simple === `claude=30 grok=10 agy=0 qwen=0 mistral=60 codex=0 backup=${simpleDef.backup}` && kinds1.reset && kinds1.tests === splitRowOf(cnfKinds.tests.weights, cnfKinds.tests.backup) &&
    kinds1.secret === splitRowOf(cnfKinds.secret.weights, 'agy') && kinds1.orch === splitRowOf(orchDef.weights, 'agy'), kinds1)

  // spec 115 section 13 (SPL-7253): Vendor split -> Code reviews. Unset it
  // shows today's rule (owner msg 10ce89de, answer T; cnf
  // env.box.agent_split_review): agy 100, backup claude, no same-vendor
  // fallback, 24 h, and Save stays off (saving unchanged sends nothing).
  // CONTROL: mistral 10 names its rule and keeps Save off. The owner's
  // numbers (msg 01c4012c: agy 70, grok 30, fallback on) save and read back
  // after a section change (PROVE_RED=review-no-save skips the click: 8o3
  // red); Reset brings today's rule back.
  const reviewRow = () => p.$$eval('[data-test=split-reviews-row] input, [data-test=split-reviews-row] select',
    (els) => els.map((e) => `${e.getAttribute('data-test').slice(14)}=${e.value}`).join(' '))
  const reviewState = async () => ({
    row: await reviewRow(),
    fallback: await p.$eval('[data-test=split-reviews-fallback]', (e) => e.checked),
    hours: await p.$eval('[data-test=split-reviews-hours]', (e) => e.value),
    save: await p.$eval('[data-test=split-reviews-save]', (e) => e.disabled),
    dflt: Boolean(await p.$('[data-test=split-reviews-default]')),
    reset: Boolean(await p.$('[data-test=split-reviews-reset]')),
  })
  const todayRow = 'claude=0 grok=0 agy=100 qwen=0 mistral=0 codex=0 backup=claude'
  await p.waitForSelector('[data-test=split-reviews-agy]', { visible: true, timeout: 10000 })
  const rv0 = await reviewState()
  ok("8o1 Code reviews shows today's rule, unset, and Save is off", rv0.row === todayRow && !rv0.fallback && rv0.hours === '24' && rv0.save && rv0.dflt && !rv0.reset, rv0)
  await setNum('[data-test=split-reviews-agy]', '90')
  await setNum('[data-test=split-reviews-mistral]', '10')
  await sleep(100)
  const rvM = { rule: await text(p, '[data-test=split-reviews-main]'), save: await p.$eval('[data-test=split-reviews-save]', (e) => e.disabled) }
  ok('8o2 CONTROL: mistral 10 names "sits on no review" and keeps Save off', rvM.rule === enLabels.split_rule_review_mistral && rvM.save, rvM)
  await setNum('[data-test=split-reviews-mistral]', '0')
  await setNum('[data-test=split-reviews-agy]', '70')
  await setNum('[data-test=split-reviews-grok]', '30')
  await p.click('[data-test=split-reviews-fallback]')
  await sleep(100)
  if (RED !== 'review-no-save') {
    await p.click('[data-test=split-reviews-save]')
    await p.waitForSelector('[data-test=split-reviews-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  }
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector('[data-test=split-reviews-agy]', { visible: true, timeout: 10000 })
  await sleep(100)
  const rv1 = await reviewState()
  ok("8o3 the owner's numbers and the fallback save and read back", rv1.row === 'claude=0 grok=30 agy=70 qwen=0 mistral=0 codex=0 backup=claude' && rv1.fallback && rv1.hours === '24' && rv1.save && rv1.reset && !rv1.dflt, rv1)
  if (rv1.reset) {
    await p.click('[data-test=split-reviews-reset]')
    await p.waitForSelector('[data-test=split-reviews-default]', { visible: true, timeout: 5000 }).catch(() => null)
  }
  const rv2 = await reviewState()
  ok("8o4 Reset brings today's rule back", rv2.row === todayRow && !rv2.fallback && rv2.hours === '24' && rv2.dflt && !rv2.reset, rv2)
  if (process.env.SPLIT_SHOT) await p.screenshot({ path: process.env.SPLIT_SHOT, fullPage: true })

  // 3c. SPL-2115 Agent takeover: per task kind the vendor order and the
  // failures allowed. The defaults show; the Secrets row offers Antigravity
  // (owner msg bc0967de, SPL-7604) and never Qwen or Codex; claude moved to the top of Simple coding with 3 failures saves, and
  // a page reload (the mock keeps it like the hub) still shows it.
  const tkOrder = (k) => attrs(p, `[data-test=takeover-${k}-order] li`, 'data-vendor').then((a) => a.join(','))
  const tkOpen = async () => {
    await p.waitForSelector('[data-test=takeover-simple_coding-order] li', { visible: true, timeout: 10000 })
    await sleep(100)
  }
  await p.click('[data-test=tenant-settings-nav-takeover]')
  await tkOpen()
  const tk0 = {
    simple: await tkOrder('simple_coding'), docs: await tkOrder('specs_and_docs'), secret: await tkOrder('secret'),
    failures: await p.$eval('[data-test=takeover-simple_coding-failures]', (e) => e.value),
    dflt: Boolean(await p.$('[data-test=takeover-simple_coding-default]')),
  }
  ok('8p Agent takeover shows the owner defaults', tk0.simple === 'mistral,agy,claude' && tk0.docs === 'agy,claude' && tk0.secret === 'claude,mistral' && tk0.failures === '2' && tk0.dflt, tk0)
  const nuTk = await notUsedOf('takeover')
  ok('8p0 Agent takeover says it is not used yet (SPL-10401)', nuTk === notUsed, nuTk)
  const secretAdd = await p.$$eval('[data-test=takeover-secret-add] option', (os) => os.map((o) => o.value).filter(Boolean))
  ok('8q the Secrets row offers Grok and Antigravity, never Qwen or Codex', secretAdd.join() === 'grok,agy', secretAdd)
  await p.select('[data-test=takeover-secret-add]', 'agy')
  await sleep(100)
  const tkA = { secret: await tkOrder('secret'), rule: Boolean(await p.$('[data-test=takeover-secret-rule]')) }
  ok('8q2 Antigravity added to Secrets shows no rule', tkA.secret === 'claude,mistral,agy' && !tkA.rule, tkA)
  await p.click('[data-test=takeover-simple_coding-up-claude]')
  await p.click('[data-test=takeover-simple_coding-up-claude]')
  await setNum('[data-test=takeover-simple_coding-failures]', '3')
  await sleep(100)
  const tk1 = await tkOrder('simple_coding')
  ok('8r up moves claude to the top of Simple coding', tk1 === 'claude,mistral,agy', tk1)
  if (RED !== 'takeover-no-save') {
    await p.click('[data-test=takeover-save]')
    await p.waitForSelector('[data-test=takeover-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  }
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await tkOpen()
  const tk2 = {
    simple: await tkOrder('simple_coding'), failures: await p.$eval('[data-test=takeover-simple_coding-failures]', (e) => e.value),
    dflt: Boolean(await p.$('[data-test=takeover-simple_coding-default]')), tests: await tkOrder('tests'),
  }
  ok('8s the new order and failures stay after a reload', tk2.simple === 'claude,mistral,agy' && tk2.failures === '3' && !tk2.dflt && tk2.tests === 'mistral,agy,claude', tk2)
  if (process.env.TAKEOVER_SHOT) await p.screenshot({ path: process.env.TAKEOVER_SHOT, fullPage: true })
  if (await p.$eval('[data-test=takeover-reset]', (e) => !e.disabled)) {
    await p.click('[data-test=takeover-reset]')
    await p.waitForSelector('[data-test=takeover-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  }
  ok('8t Reset to defaults puts the order back', (await tkOrder('simple_coding')) === 'mistral,agy,claude', await tkOrder('simple_coding'))

  // 4. Channels: no-fallback + archive
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  const chans = await attrs(p, '[data-test=tenant-channel-row]', 'data-channel')
  ok('9 Channels lists default and private channels', chans.includes('lobby') && chans.includes('secret'), chans)
  ok('9b a default channel offers no Archive', !(await p.$('[data-test=tenant-channel-row][data-channel=lobby] [data-test=tenant-channel-archive]')))
  await p.click('[data-test=tenant-channel-row][data-channel=design] [data-test=tenant-channel-fallback]')
  await sleep(400)
  const flag = await p.$eval('[data-test=tenant-channel-row][data-channel=design] [data-test=tenant-channel-fallback]', (e) => e.checked)
  ok('10 Channels switches fallback off', flag === false)
  await p.click('[data-test=tenant-channel-row][data-channel=design] [data-test=tenant-channel-archive]')
  await p.waitForSelector('[data-test=tenant-channel-archive-ok]', { visible: true, timeout: 5000 })
  await p.click(RED === 'no-archive' ? '[data-test=tenant-channel-archive-cancel]' : '[data-test=tenant-channel-archive-ok]')
  await sleep(500)
  ok('11 Channels archives (after the confirmation)', !(await attrs(p, '[data-test=tenant-channel-row]', 'data-channel')).includes('design'))

  // 5. General: the tenant name
  await p.click('[data-test=tenant-settings-nav-general]')
  await p.waitForSelector('[data-test=tenant-general-name]', { visible: true, timeout: 10000 })
  await p.focus('[data-test=tenant-general-name]')
  await p.$eval('[data-test=tenant-general-name]', (e) => e.select())
  await p.type('[data-test=tenant-general-name]', 'Renamed tenant')
  await p.click('[data-test=tenant-general-save]')
  await p.waitForSelector('[data-test=tenant-general-notice]', { visible: true, timeout: 5000 }).catch(() => null)
  const general = { value: await p.$eval('[data-test=tenant-general-name]', (e) => e.value), notice: await text(p, '[data-test=tenant-general-notice]'), error: await text(p, '[data-test=tenant-general-error]') }
  ok('12 General saves the tenant name', general.value === 'Renamed tenant' && general.notice !== '', general)
  // CLE-77819: General -> "Who can archive topics" (default everyone), saved
  const policy0 = await p.$eval('[data-test=tenant-general-archive-policy]', (e) => ({ value: e.value, options: [...e.options].map((o) => o.value), labels: [...e.options].map((o) => o.textContent.trim()) }))
  await p.select('[data-test=tenant-general-archive-policy]', 'admins')
  await p.click('[data-test=tenant-general-save]')
  await sleep(500)
  const policy1 = { value: await p.$eval('[data-test=tenant-general-archive-policy]', (e) => e.value), error: await text(p, '[data-test=tenant-general-error]') }
  ok('12b General: Who can archive topics defaults to everyone, offers the three, saves admins',
    policy0.value === 'everyone' && policy0.options.join() === 'everyone,admins,starter' && policy0.labels.every((l) => l && !l.startsWith('tenant_settings.')) &&
    policy1.value === 'admins' && policy1.error === '', { policy0, policy1 })

  // 5b. Performance (spec 066 L7): the canned summary, ranked by p75
  const perfRows = () => p.$$eval('[data-test=tenant-perf-row]', (els) => els.map((e) => ({
    metric: e.getAttribute('data-metric'),
    label: e.querySelector('[data-test=tenant-perf-metric]')?.textContent.trim(),
    n: Number(e.querySelector('[data-test=tenant-perf-n]')?.textContent.trim()),
    p75: Number(e.querySelector('[data-test=tenant-perf-p75]')?.textContent.trim()),
    p95: e.querySelector('[data-test=tenant-perf-p95]')?.textContent.trim(),
    change: e.querySelector('[data-test=tenant-perf-change]')?.textContent.trim(),
  })))
  await p.click('[data-test=tenant-settings-nav-performance]')
  await p.waitForSelector('[data-test=tenant-perf-row]', { visible: true, timeout: 10000 })
  const perf7 = await perfRows()
  ok('16 Performance shows the canned summary, slowest p75 first, readable labels', perf7.length === 6 && perf7[0].metric === 'load_messages' &&
    perf7.every((r, i) => i === 0 || perf7[i - 1].p75 >= r.p75) && perf7.every((r) => r.label && !r.label.startsWith('tenant_settings.')), perf7)
  ok('16b n beside every percentile; p95 hidden under n = 50', perf7.every((r) => r.n > 0) &&
    perf7.filter((r) => r.n < 50).every((r) => r.p95 === '—') && perf7.filter((r) => r.n >= 50).every((r) => /^[0-9]+$/.test(r.p95)), perf7)
  const perfParts = await p.$$eval('[data-test=tenant-perf-parts-row]', (els) => els.map((e) => ({
    group: `${e.getAttribute('data-device')}/${e.getAttribute('data-visit')}`,
    parts: [...e.querySelectorAll('[data-part]')].map((c) => `${c.getAttribute('data-part')}:${/^[0-9]+$/.test(c.textContent.trim())}`).join(),
  })))
  ok('16e the opening time in parts: phone and desktop apart, first and repeat visit apart', perfParts.map((r) => r.group).join() === 'desktop/first,desktop/repeat,phone/first,phone/repeat' &&
    perfParts.every((r) => r.parts === 'all:true,net:true,files:true,start:true,wait:true,show:true'), perfParts)
  await p.select('[data-test=tenant-perf-days]', '30')
  await p.waitForFunction((n0) => Number(document.querySelector('[data-test=tenant-perf-n]')?.textContent) === n0 * 4, { timeout: 5000 }, perf7[0].n).catch(() => null)
  const perf30 = await perfRows()
  ok('16c the 30-day window reads again', perf30.length === 6 && perf30[0].n === perf7[0].n * 4, { n7: perf7[0].n, n30: perf30[0].n })
  await p.type('[data-test=tenant-perf-build]', '1.3.11')
  if (RED !== 'no-compare') await p.type('[data-test=tenant-perf-build-b]', '1.3.12')
  await p.click('[data-test=tenant-perf-apply]')
  await p.waitForSelector('[data-test=tenant-perf-table][data-compare="1"]', { visible: true, timeout: 5000 }).catch(() => null)
  const perfAB = await perfRows()
  ok('16d a second build compares the two (B minus A at p75)', perfAB.length === 6 && perfAB.every((r) => /^[-+]?[0-9]+$/.test(r.change || '')) && perfAB[0].change.startsWith('-'), perfAB)

  // 6. phone: the list is level 2, a section level 3
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.goto(server.base + '/tenant-settings', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=tenant-settings-nav-general]', { visible: true, timeout: 10000 })
  ok('13 phone: /tenant-settings is the list of sections', path(p).endsWith('/tenant-settings') && !(await p.$('[data-test=tenant-settings-content] [data-test=tenant-settings-general]')))
  await p.click('[data-test=tenant-settings-nav-general]')
  await p.waitForSelector('[data-test=tenant-settings-general]', { visible: true, timeout: 10000 })
  const navHidden = await p.$eval('[data-test=tenant-settings-nav]', (e) => getComputedStyle(e).display === 'none')
  ok('14 phone: a section opens full width, the list hidden', navHidden)
  await p.goto(server.base + '/tenant-settings/performance', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=tenant-perf-row]', { visible: true, timeout: 10000 })
  const phonePerf = await p.evaluate(() => {
    const rows = [...document.querySelectorAll('[data-test=tenant-perf-row], [data-test=tenant-perf-parts-row]')]
    const head = document.querySelector('[data-test=tenant-perf-table] thead')
    return {
      rows: rows.length,
      fits: rows.every((r) => r.getBoundingClientRect().right <= window.innerWidth + 1),
      pageScrollX: document.documentElement.scrollWidth > window.innerWidth + 1,
      headHidden: !!head && getComputedStyle(head).display === 'none',
    }
  })
  ok('14b phone: Performance shows one card per group, no sideways scroll', phonePerf.rows === 10 && phonePerf.fits && !phonePerf.pageScrollX && phonePerf.headHidden, phonePerf)
  // 6b. SPL-2244 (owner, phone, 17 members: "I cannot scroll the screen"):
  // Members scrolls by a finger swipe and by the wheel that start on a member
  // row, down to the last member, above the composer dock. The mock seeds 4
  // members, so the list is padded to 20 rows with copies of the first row
  // (the same layout as 20 real ones).
  for (const [vw, vh] of [[412, 915], [360, 800]]) {
    await p.setViewport({ width: vw, height: vh, isMobile: true, hasTouch: true })
    await p.goto(server.base + '/tenant-settings/members', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await p.waitForSelector('[data-test=tenant-settings-members] [data-test=users-row]', { visible: true, timeout: 10000 })
    if (RED === 'nested-scroller') await p.addStyleTag({ content: '.users-page--embedded .users-body { overflow-y: auto !important; overscroll-behavior: contain !important }' })
    await p.evaluate(() => {
      const ul = document.querySelector('[data-test=tenant-settings-members] [data-test=users-members]')
      const li = ul.querySelector('li')
      while (ul.children.length < 20) ul.appendChild(li.cloneNode(true))
    })
    const scrollTop = () => p.$eval('[data-test=tenant-settings]', (e) => Math.round(e.scrollTop))
    const swipe = async () => {
      const cdp = await p.target().createCDPSession()
      const pt = (y) => [{ x: Math.round(vw / 2), y: Math.round(y) }]
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(vh * 0.7) })
      for (let i = 1; i <= 12; i++) {
        await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(vh * 0.7 - (vh * 0.45 * i) / 12) })
        await sleep(16)
      }
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
      await cdp.detach()
      await sleep(400)
    }
    for (let i = 0; i < 6; i++) await swipe()
    const touched = await scrollTop()
    const last = await p.evaluate(() => {
      const rows = [...document.querySelectorAll('[data-test=tenant-settings-members] [data-test=users-row]')]
      const r = rows[rows.length - 1].getBoundingClientRect()
      const dock = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--composer-dock-h')) || 0
      const hit = document.elementFromPoint(window.innerWidth / 2, r.bottom - 4)
      return { rows: rows.length, bottom: Math.round(r.bottom), visibleBottom: Math.round(window.innerHeight - dock), hitIsLast: !!hit && hit.closest('[data-test=users-row]') === rows[rows.length - 1] }
    })
    ok(`14c phone ${vw}x${vh}: a swipe on the Members rows scrolls to the last member, above the composer dock`, touched > 0 && last.rows >= 20 && last.bottom <= last.visibleBottom && last.hitIsLast, { touched, ...last })
    await p.$eval('[data-test=tenant-settings]', (e) => { e.scrollTop = 0 })
    await p.mouse.move(vw / 2, vh * 0.6)
    await p.mouse.wheel({ deltaY: 400 })
    await sleep(400)
    const wheeled = await scrollTop()
    ok(`14d phone ${vw}x${vh}: the wheel on the Members rows scrolls the page`, wheeled > 0, { wheeled })
  }
  ok('15 no page errors', errors.length === 0, errors)

  // 7. spec 073 4.7: a biz_owner (keys.manage, no agents.join) sees the
  // Agents list but no join-token controls. The mock me() plays one when
  // spool.mock.me is set (PROVE_RED=biz-sees-join leaves it unset: red).
  const q = await browser.newPage()
  await pinAgentIdClock(q)
  await q.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await q.evaluate((red) => {
    if (red !== 'biz-sees-join') {
      localStorage.setItem('spool.mock.me', JSON.stringify({ role: 'biz_owner', permissions: ['members.invite', 'members.roles', 'tenant.settings', 'keys.manage', 'audit.read'] }))
    }
  }, RED)
  await q.goto(server.base + '/tenant-settings/agents', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await q.waitForSelector('[data-test=tenant-agent-row]', { visible: true, timeout: 10000 }).catch(() => null)
  await sleep(500)
  const bizRows = (await attrs(q, '[data-test=tenant-agent-row]', 'data-agent')).length
  const bizJoin = Boolean(await q.$('[data-test=join-tokens], [data-test=join-token-new], [data-test=join-seat-revoke]'))
  ok('17 a biz_owner sees the agents but no join-token or Revoke seat control', bizRows > 0 && !bizJoin, { bizRows, bizJoin })
  // 7a. spec 147 7.2 (R6, SPL-2676): the workspace's agent caps, read-only.
  // The mock tenant is example-ws with the section 8 caps and some live
  // seats; the table shows cap, live and a badge per vendor and no control.
  await q.evaluate((red) => {
    if (red !== 'caps-unset') {
      localStorage.setItem('spool.mock.agent_caps', JSON.stringify({ 'example-ws': { claude: 1, grok: 1, agy: 2, mistral: 1 } }))
    }
    localStorage.setItem('spool.mock.agent_caps_live', JSON.stringify({ 'example-ws': { claude: 1, agy: 1, qwen: 2 } }))
  }, RED)
  await q.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await q.waitForSelector('[data-test=tenant-agent-cap-row]', { visible: true, timeout: 10000 }).catch(() => null)
  const capRows = await q.$$eval('[data-test=tenant-agent-cap-row]', (rs) => rs.map((r) => [
    r.dataset.vendor, r.querySelector('[data-test=tenant-agent-cap]').textContent.trim(),
    r.querySelector('[data-test=tenant-agent-cap-live]').textContent.trim(), r.dataset.status].join(':')))
  ok('17b Agents shows the workspace caps per vendor: cap, live and status (qwen unlimited)', capRows.join() ===
    'claude:1:1:at_limit,grok:1:0:available,agy:2:1:available,mistral:1:0:available,qwen:' + capRows[4]?.split(':')[1] + ':2:unlimited' +
    ',codex:' + capRows[4]?.split(':')[1] + ':0:unlimited' &&
    !/^[0-9]+$/.test(capRows[4]?.split(':')[1] || '0'), capRows)
  const capControls = await q.$$eval('[data-test=tenant-settings-agent-caps] input, [data-test=tenant-settings-agent-caps] button, [data-test=tenant-settings-agent-caps] select', (xs) => xs.length).catch(() => -1)
  ok('17c the caps table is read-only: no input, button or select', capControls === 0, { capControls })
  await q.evaluate(() => { localStorage.removeItem('spool.mock.agent_caps'); localStorage.removeItem('spool.mock.agent_caps_live') })
  await q.evaluate(() => localStorage.removeItem('spool.mock.me'))
  await q.close()

  // 8. spec 121 T204: /embed, the workspace owner's embed admin page (the
  // mock me() null plays the owner). Create (disabled, keyless), origins +
  // the switch saved, a first key shown once and gone on Close, a second key
  // only after a confirm, a bad origin refused. A member who is not the
  // owner gets the one line and no form (PROVE_RED=embed-non-owner: red).
  const e = await browser.newPage()
  await pinAgentIdClock(e)
  e.on('pageerror', (x) => errors.push(String(x && x.message)))
  await e.goto(server.base + '/embed', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await e.waitForSelector('[data-test=embed-create-form]', { visible: true, timeout: 10000 }).catch(() => null)
  ok('18a /embed shows the create form and no embed yet', Boolean(await e.$('[data-test=embed-create-form]')) && (await e.$$('[data-test=embed-row]')).length === 0)
  await e.type('[data-test=embed-new-id]', 'site-one')
  await e.type('[data-test=embed-new-origins]', 'https://Shop.example.com')
  await e.click('[data-test=embed-create]')
  await e.waitForSelector('[data-test=embed-row][data-id=site-one]', { timeout: 10000 }).catch(() => null)
  const made = await e.$eval('[data-test=embed-row][data-id=site-one]', (r) => ({
    enabled: r.dataset.enabled, origins: r.querySelector('[data-test=embed-origins]').value, key: r.querySelector('[data-test=embed-key-id]').textContent.trim(),
  })).catch(() => null)
  ok('18b a new embed is disabled, keyless, its origin lower-cased', made && made.enabled === 'false' && made.origins === 'https://shop.example.com' && made.key !== '', made)
  await e.click('[data-test=embed-row][data-id=site-one] [data-test=embed-enabled]')
  await e.click('[data-test=embed-row][data-id=site-one] [data-test=embed-save]')
  await e.waitForSelector('[data-test=embed-row][data-id=site-one][data-enabled=true]', { timeout: 10000 }).catch(() => null)
  ok('18c Save turns the embed on', Boolean(await e.$('[data-test=embed-row][data-id=site-one][data-enabled=true]')))
  await e.click('[data-test=embed-row][data-id=site-one] [data-test=embed-key-new]')
  await e.waitForSelector('[data-test=embed-key-private]', { visible: true, timeout: 10000 }).catch(() => null)
  const key1 = await text(e, '[data-test=embed-key-private]')
  await e.click('[data-test=embed-key-close]')
  await sleep(200)
  const gone = await e.evaluate((k) => !document.body.innerText.includes(k), key1)
  ok('18d the first key is shown once, then gone from the page on Close', key1.startsWith('mock-private-') && gone, { key1, gone })
  await e.click('[data-test=embed-row][data-id=site-one] [data-test=embed-key-new]')
  const confirmShown = Boolean(await e.waitForSelector('[data-test=embed-key-confirm]', { visible: true, timeout: 5000 }).catch(() => null))
  if (confirmShown) await e.click('[data-test=embed-key-confirm]')
  await e.waitForSelector('[data-test=embed-key-private]', { visible: true, timeout: 10000 }).catch(() => null)
  const key2 = await text(e, '[data-test=embed-key-private]')
  ok('18e a second key needs a confirm and is a new key', confirmShown && key2.startsWith('mock-private-') && key2 !== key1, { confirmShown, key2 })
  await e.click('[data-test=embed-key-close]')
  await e.$eval('[data-test=embed-row][data-id=site-one] [data-test=embed-origins]', (t) => { t.value = '' })
  await e.type('[data-test=embed-row][data-id=site-one] [data-test=embed-origins]', 'http://shop.example.com')
  await e.click('[data-test=embed-row][data-id=site-one] [data-test=embed-save]')
  await e.waitForSelector('[data-test=embed-admin-error]', { visible: true, timeout: 10000 }).catch(() => null)
  ok('18f an http origin is refused with the reason', (await text(e, '[data-test=embed-admin-error]')).includes('http://shop.example.com'), await text(e, '[data-test=embed-admin-error]'))
  await e.evaluate((red) => {
    if (red !== 'embed-non-owner') {
      localStorage.setItem('spool.mock.me', JSON.stringify({ role: 'admin', permissions: ['members.invite', 'tenant.settings', 'keys.manage'] }))
    }
  }, RED)
  await e.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await e.waitForSelector('[data-test=embed-admin-blocked], [data-test=embed-create-form]', { timeout: 10000 }).catch(() => null)
  const reason = await e.$eval('[data-test=embed-admin-blocked]', (x) => x.dataset.reason).catch(() => '')
  ok('18g a member who is not the owner sees one line and no form', reason === 'embed.not_owner' && !(await e.$('[data-test=embed-create-form]')), { reason })
  await e.evaluate(() => localStorage.removeItem('spool.mock.me'))
  await e.close()
  ok('18h no page errors on /embed', errors.length === 0, errors)

  // 9. SPL-4452 (row 4 of SPL-4422): a member without the section's
  // permission opens each section by URL. The hub answers its reader 403
  // and the browser logged one console line per read (n=20, dev crawl).
  // Each section now waits for /v1/view/me and shows the no-access line
  // with no read: the mock records every read the hub would refuse
  // (SPOOL_MOCK_403) and the count must be 0. /users lands on Members.
  // RED: the sections before the gate read first (the parent commit).
  const DEV = { role: 'developer', permissions: ['topics.read', 'notes.send', 'agents.command', 'channels.manage', 'docs.read', 'docs.write'] }
  const mctx = await browser.createBrowserContext()
  const m = await mctx.newPage()
  await pinAgentIdClock(m)
  const mErrors = []
  m.on('pageerror', (x) => mErrors.push(String(x && x.message)))
  await m.evaluateOnNewDocument((dev) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Member', email: 'member@example.com', t: 'mock' }))
      localStorage.setItem('spool.mock.me', JSON.stringify(dev))
    } catch { /* about:blank */ }
  }, DEV)
  const refused = {}
  const noAccess = {}
  for (const where of ['members', 'agents', 'split', 'ai-vendors', 'vendor-limits', 'agent-keys', 'takeover', 'channels', 'general', 'posts', 'hours', 'performance', '/users']) {
    const url = where.startsWith('/') ? where : '/tenant-settings/' + where
    await m.goto(server.base + url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    // takeover reads GET /v1/takeover-ladder, open to any member (SPL-2115)
    const line = { 'agent-keys': '[data-test=vk-forbidden]', 'ai-vendors': '[data-test=av-forbidden]', 'vendor-limits': '[data-test=vlim-forbidden]' }[where] || '[data-test=tenant-section-forbidden]'
    if (where !== 'takeover') noAccess[where] = Boolean(await m.waitForSelector(line, { visible: true, timeout: 10000 }).catch(() => null))
    await sleep(300)
    refused[where] = await m.evaluate(() => globalThis.SPOOL_MOCK_403 || [])
  }
  const reads = Object.values(refused).flat()
  ok('19a a member opening the 12 sections and /users by URL makes 0 reads the hub answers 403', reads.length === 0, refused)
  const shut = Object.entries(noAccess).filter(([, v]) => !v).map(([w]) => w)
  ok('19b each refused section shows its no-access line instead of a load error', shut.length === 0, noAccess)
  ok('19c no page errors as a member', mErrors.length === 0, mErrors)
  await mctx.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
