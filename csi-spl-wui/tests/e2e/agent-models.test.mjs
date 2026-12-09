// spec 184 row W1 (SPL-6725): Tenant settings -> Vendor split -> Default
// model per vendor and task kind, proved in a REAL browser against the mock
// bundle (the mock plays an admin, tenant-settings-mock.mjs).
//
// The table shows one row per kind (Every kind first) and one <select> per
// vendor (owner HUM-10 msg dab5efc8: a datalist input is a plain text box on
// Android Chrome); each select offers its vendor's latest box reading as
// choices, and the reading line names its box, time and CLI version. A select
// cannot produce a bad model; the syntax guard is proved by planting an option
// with a space. A chosen model saves, a kind cell shows its vendor's Every kind
// model as its empty option, a stored model no reading holds stays the selected
// option (step 6b), and the saved cells read back after a section change. The
// table scrolls inside its card: the page never scrolls sideways, at 1400 px or
// on a phone.
//
// Plant the defect and watch it go red (Save is forced on with "a b" in a
// cell: the click saves nothing, so steps 5 and 6 go red; seen 2026-11-28):
//   PROVE_RED=space-save node tests/e2e/agent-models.test.mjs
// Red control of the dropdowns: run this file against a generated bundle of
// the datalist version (origin/master d5e66eaed's AgentModels.vue): steps 1 and
// 2 print FAIL (the cells are INPUT, 48 text boxes, 54 datalist hooks) and the
// run then aborts at step 3 (\"Element is not a <select> element\"), exit 1
// (seen 2026-11-29).
//
// Run:
//   pnpm run test:e2e agent-models
//   BASE_URL=<generated bundle> pnpm run test:e2e agent-models
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''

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
const value = (p, sel) => p.$eval(sel, (e) => e.value).catch(() => null)
const saveOff = (p) => p.$eval('[data-test=agent-models-save]', (e) => e.disabled)
const pageFits = (p) => p.evaluate(() => ({ vw: innerWidth, sw: document.documentElement.scrollWidth }))
const en = createRequire(import.meta.url)('../../i18n/locales/en.json').tenant_settings

/** Choose a cell's option the way a person does: puppeteer fires input and change, so v-model sees it. */
async function choose(p, sel, v) {
  const done = await p.select(sel, v)
  if (done.length !== 1) throw new Error(`no option ${JSON.stringify(v)} in ${sel}`)
}

/** A model no box has read: plant its option in the select (a cell offers only readings and its stored value), then pick it. */
async function chooseUnread(p, sel, v) {
  await p.$eval(sel, (e, m) => { const o = document.createElement('option'); o.value = m; o.textContent = m; e.appendChild(o) }, v)
  await choose(p, sel, v)
}

/** The cell as the owner sees it: its tag, selected option, every option's value and the empty option's label. */
const cellState = (p, sel) => p.$eval(sel, (e) => ({
  tag: e.tagName, value: e.value, selected: e.selectedOptions?.[0]?.value ?? null,
  options: [...(e.options || [])].map((o) => o.value), emptyLabel: e.options?.[0]?.textContent.trim() ?? null,
})).catch(() => ({ tag: null, value: null, selected: null, options: [], emptyLabel: null }))

/* spec 061 FR-004: pin the browser's agent-id clock before LEGACY_ID_UNTIL */
const pinAgentIdClock = (p) => p.evaluateOnNewDocument(() => { globalThis.SPOOL_AGENT_ID_NOW = '2026-10-02T12:00:00Z' })

const cell = (kind, v) => `[data-test=agent-model-${kind}-${v}]`

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await pinAgentIdClock(p)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => localStorage.setItem('spool.mock.session',
    JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' })))
  await p.goto(server.base + '/tenant-settings/split', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(cell('all', 'claude'), { visible: true, timeout: NAV_TIMEOUT })

  // 1. the table: Every kind then the seven kinds, six vendor selects each, all empty = CLI default
  const shape = await p.evaluate(() => {
    const rows = [...document.querySelectorAll('[data-test=agent-models] tbody tr')]
    const cells = [...document.querySelectorAll('[data-test=agent-models] tbody td > *')]
    return { rows: rows.map((r) => r.getAttribute('data-test').slice(12)), selects: rows.map((r) => r.querySelectorAll('select').length),
      texts: document.querySelectorAll('[data-test=agent-models] tbody input').length, notSelect: cells.filter((c) => c.tagName !== 'SELECT').length,
      filled: [...document.querySelectorAll('[data-test=agent-models] tbody select')].filter((i) => i.value !== '').length }
  })
  const first = await cellState(p, cell('tests', 'grok'))
  ok('1 eight rows (Every kind first), six vendor selects each, no text box, all empty = CLI default',
    shape.rows.join() === 'all,specs_and_docs,tests,simple_coding,complex_coding,i18n,secret,orchestration' && shape.selects.every((n) => n === 6) &&
    shape.texts === 0 && shape.notSelect === 0 && shape.filled === 0 && first.tag === 'SELECT' && first.emptyLabel === en.models_cli_default, { ...shape, first })

  // 2. N1: the choices are the latest box reading, with its box, time and CLI version; no datalist is left
  const grok = await cellState(p, cell('tests', 'grok'))
  const claude = await cellState(p, cell('tests', 'claude'))
  const grokLine = await text(p, '[data-test=agent-model-reading-grok]')
  const qwenLine = await text(p, '[data-test=agent-model-reading-qwen]')
  const qwen = await cellState(p, cell('tests', 'qwen'))
  const lists = await p.$$eval('datalist, [list]', (es) => es.length)
  ok('2 grok offers its newest reading (box-b, 2026-11-27 18:02 UTC, CLI 1.0.92) after the empty option; qwen has none yet; no datalist',
    grok.options.join() === ',grok-4.7,grok-4.6' && claude.options.join() === ',fable,opus,sonnet' && qwen.options.join() === '' &&
    lists === 0 && grokLine === 'Grok: models read 2026-11-27 18:02 UTC on box-b, CLI 1.0.92' &&
    qwenLine === 'Qwen: no box has read its models yet', { grok: grok.options, claude: claude.options, qwen: qwen.options, lists, grokLine, qwenLine })

  // 2b. SPL-7447 (owner HUM-10, t1 bec13d31): every vendor with a list source shows its models in every kind's
  // select: claude (Anthropic aliases), grok, mistral and agy (Google Antigravity: Google and Anthropic ids)
  const want = {
    claude: ',fable,opus,sonnet',
    grok: ',grok-4.7,grok-4.6',
    mistral: ',mistral-large-latest,mistral-large,mistral-vibe-cli-latest,mistral-medium-3.5',
    agy: ',gemini-4-neon-high,gemini-4-carbon-medium,gemini-pro-orchestrator,claude-opus-5-5-high,claude-sonnet-5-5-medium',
    /* SPL-7545 (owner HUM-10, t1 bec13d31 msg 21cb084d): Codex offered only "CLI default"; its box reading now fills it */
    codex: ',gpt-6-luna,gpt-5.6-luna',
  }
  for (const [v, opts] of Object.entries(want)) {
    const got = []
    for (const k of ['all', 'specs_and_docs', 'complex_coding', 'orchestration']) got.push((await cellState(p, cell(k, v))).options.join())
    const line = await text(p, `[data-test=agent-model-reading-${v}]`)
    ok(`2b ${v}: every kind's select lists its models, and its reading line names a box`,
      got.every((o) => o === opts) && line.includes('box-') && !line.includes('no box'), { got: got[0], line })
  }

  // 3. CONTROL: a select cannot produce a bad model; the guard still marks a planted "a b", names the rule and keeps Save off
  await chooseUnread(p, cell('all', 'claude'), 'a b')
  await p.waitForSelector('[data-test=agent-models-bad]', { visible: true, timeout: 5000 }).catch(() => null)
  const bad = { off: await saveOff(p), line: await text(p, '[data-test=agent-models-bad]'), invalid: await p.$eval(cell('all', 'claude'), (e) => e.getAttribute('aria-invalid')) }
  ok('3 CONTROL: a planted "a b" names the rule, marks the cell and keeps Save off', bad.off === true && bad.line === en.error.bad_model && bad.invalid === 'true', bad)

  // 4. a chosen model: the kind cells of that vendor show it as their empty option
  await choose(p, cell('all', 'claude'), RED === 'space-save' ? 'a b' : 'sonnet')
  await choose(p, cell('complex_coding', 'claude'), 'opus')
  await choose(p, cell('tests', 'grok'), 'grok-4.6')
  const fallback = (await cellState(p, cell('tests', 'claude'))).emptyLabel
  ok('4 a kind cell shows its vendor\'s Every kind model as its empty option', RED === 'space-save' || fallback === 'sonnet', fallback)

  // 5. Save; a section change and back reads the cells from the (mock) hub
  if (RED === 'space-save') await p.$eval('[data-test=agent-models-save]', (e) => { e.disabled = false })
  await p.click('[data-test=agent-models-save]')
  await p.waitForSelector('[data-test=agent-models-notice], [data-test=agent-models-error]', { visible: true, timeout: 5000 }).catch(() => null)
  const notice = await text(p, '[data-test=agent-models-notice]')
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector(cell('all', 'claude'), { visible: true, timeout: 10000 })
  await p.waitForFunction((s) => document.querySelector(s)?.value === 'opus', { timeout: 5000 }, cell('complex_coding', 'claude')).catch(() => null)
  const back = { all: await value(p, cell('all', 'claude')), cc: await value(p, cell('complex_coding', 'claude')), grok: await value(p, cell('tests', 'grok')), off: await saveOff(p) }
  ok('5 the models save and read back after a section change', notice === en.saved && back.all === 'sonnet' && back.cc === 'opus' && back.grok === 'grok-4.6' && back.off === true, { notice, ...back })

  // 6. emptied, a cell drops back to the CLI default
  await choose(p, cell('tests', 'grok'), '')
  await p.click('[data-test=agent-models-save]')
  await p.waitForFunction(() => document.querySelector('[data-test=agent-models-save]')?.disabled === true, { timeout: 5000 }).catch(() => null)
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector(cell('complex_coding', 'claude'), { visible: true, timeout: 10000 })
  await p.waitForFunction((s) => document.querySelector(s)?.value === 'opus', { timeout: 5000 }, cell('complex_coding', 'claude')).catch(() => null)
  const cleared = { v: await value(p, cell('tests', 'grok')), ph: (await cellState(p, cell('tests', 'grok'))).emptyLabel, cc: await value(p, cell('complex_coding', 'claude')) }
  ok('6 an emptied cell saves as the CLI default, the others stay', cleared.v === '' && cleared.ph === en.models_cli_default && cleared.cc === 'opus', cleared)

  // 6b. a stored model no reading holds (qwen has none) is still the selected option after the page reloads its cells:
  //     opening the page never drops or changes it, and Save stays off
  await chooseUnread(p, cell('complex_coding', 'qwen'), 'legacy-model-1')
  await p.click('[data-test=agent-models-save]')
  await p.waitForFunction(() => document.querySelector('[data-test=agent-models-save]')?.disabled === true, { timeout: 5000 }).catch(() => null)
  await p.click('[data-test=tenant-settings-nav-channels]')
  await p.waitForSelector('[data-test=tenant-channel-row]', { visible: true, timeout: 10000 })
  await p.click('[data-test=tenant-settings-nav-split]')
  await p.waitForSelector(cell('complex_coding', 'qwen'), { visible: true, timeout: 10000 })
  await p.waitForFunction((s) => document.querySelector(s)?.value === 'legacy-model-1', { timeout: 5000 }, cell('complex_coding', 'qwen')).catch(() => null)
  const kept = await cellState(p, cell('complex_coding', 'qwen'))
  const keptOff = await saveOff(p)
  ok('6b a stored model missing from the reading is still the selected option, and Save stays off',
    kept.tag === 'SELECT' && kept.selected === 'legacy-model-1' && kept.options.join() === ',legacy-model-1' && keptOff === true, { ...kept, keptOff })

  // 7. the table scrolls inside its card, never the page (1400 px and a phone)
  const wide = await pageFits(p)
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.goto(server.base + '/tenant-settings/split', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(cell('all', 'claude'), { visible: true, timeout: NAV_TIMEOUT })
  const phone = await pageFits(p)
  ok('7 no sideways page scroll at 1400 px or 390 px', wide.sw <= wide.vw && phone.sw <= phone.vw, { wide, phone })
  ok('8 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
