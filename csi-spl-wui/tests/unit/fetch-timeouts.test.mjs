// Refactor round 3, row 6: every raw fetch() in these composables and pages
// carries a timeout signal, so a hung connection ends in 'failed' instead of
// an endless spinner. This pins the budgets and that each call site passes
// `signal:` built from them.
// Refactor round 7, row 1: the scan is the rule; round 6's per-site assertions stay as the budget check.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  DOC_READ_TIMEOUT_MS, DOC_WRITE_TIMEOUT_MS, REVISION_FETCH_MS, docFetchTimeoutMs,
  BOOT_READ_TIMEOUT_MS, ROSTER_READ_TIMEOUT_MS, ACCOUNT_CALL_TIMEOUT_MS,
  HUB_READ_TIMEOUT_MS, HUB_WRITE_TIMEOUT_MS,
} from '../../src/utils/fetch-timeouts.mjs'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')

/**
 * Parse a fetch call's init object from its balanced parentheses.
 * @param {string} src - The file's source text.
 * @param {number} pos - The offset of the `fetch(` call.
 * @returns {string} The init object as text, or '' if not found.
 */
function parseFetchInit(src, pos) {
  let depth = 0
  let start = -1
  let end = -1
  for (let i = pos; i < src.length; i++) {
    if (src[i] === '(') {
      if (depth === 0) start = i + 1
      depth++
    } else if (src[i] === ')') {
      depth--
      if (depth === 0 && start >= 0) {
        end = i
        break
      }
    }
  }
  if (start < 0 || end < 0) return ''
  const args = src.slice(start, end).trim()
  if (!args.includes('{')) return ''
  // Extract the last argument (the init object)
  const lastComma = args.lastIndexOf(',')
  const init = lastComma >= 0 ? args.slice(lastComma + 1).trim() : args
  return init.startsWith('{') && init.endsWith('}') ? init : ''
}

/**
 * Check if a fetch call's init object contains `signal:`.
 * @param {string} init - The init object as text.
 * @returns {boolean} True if `signal:` is present.
 */
function hasSignal(init) {
  return /\bsignal\s*:/.test(init)
}

/**
 * Walk all .ts, .mjs, and .vue files under `src/` and require `signal:` in every `await fetch(` call.
 * Exclude `src/node/test/` (test servers).
 */
describe('fetch timeouts: every fetch call has a signal', () => {
  const files = []
  const walk = (dir) => {
    for (const f of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, f.name)
      if (f.isDirectory()) {
        if (f.name === 'node' && dir.endsWith('src')) continue // Skip src/node/
        walk(path)
      } else if (f.isFile() && /\.(ts|mjs|vue)$/.test(f.name)) {
        files.push(path)
      }
    }
  }
  walk(SRC)

  for (const file of files) {
    it(`file ${file.slice(SRC.length + 1)} has signal: in every await fetch( call`, () => {
      const src = readFileSync(file, 'utf8')
      const lines = src.split('\n')
      for (let i = 0; i < lines.length; i++) {
        const line = lines[i]
        const pos = line.indexOf('await fetch(')
        if (pos < 0) continue
        const init = parseFetchInit(src, src.indexOf(line) + pos)
        if (!init) continue
        assert.ok(hasSignal(init), `${file}:${i + 1}: missing signal: in fetch call init: ${init}`)
      }
    })
  }
})

describe('fetch timeouts', () => {
  it('orders the budgets: write > read > 0, revision > 0', () => {
    assert.ok(DOC_READ_TIMEOUT_MS > 0)
    assert.ok(DOC_WRITE_TIMEOUT_MS > DOC_READ_TIMEOUT_MS)
    assert.ok(REVISION_FETCH_MS > 0)
  })

  it('gives the boot and roster reads a budget and a checkout / keys call no less than a doc write (refactor r4-03)', () => {
    assert.ok(BOOT_READ_TIMEOUT_MS > 0)
    assert.ok(ROSTER_READ_TIMEOUT_MS > 0)
    assert.ok(ACCOUNT_CALL_TIMEOUT_MS >= DOC_WRITE_TIMEOUT_MS)
  })

  it('gives a hub read a budget and a hub write no less than a doc write (refactor r6-01)', () => {
    assert.ok(HUB_READ_TIMEOUT_MS > 0)
    assert.ok(HUB_WRITE_TIMEOUT_MS >= DOC_WRITE_TIMEOUT_MS)
  })

  it('gives a workspace docs GET the read budget and a PUT / DELETE the write one', () => {
    assert.equal(docFetchTimeoutMs(undefined), DOC_READ_TIMEOUT_MS)
    assert.equal(docFetchTimeoutMs('get'), DOC_READ_TIMEOUT_MS)
    assert.equal(docFetchTimeoutMs('PUT'), DOC_WRITE_TIMEOUT_MS)
    assert.equal(docFetchTimeoutMs('DELETE'), DOC_WRITE_TIMEOUT_MS)
  })

  const sites = [
    ['composables/useLive.ts', /\/v1\/wui\/revision`, \{[^}]*signal: AbortSignal\.timeout\(REVISION_FETCH_MS\)/],
    ['composables/usePaletteItems.ts', /\/v1\/docs\/tree\.json`, \{[^}]*signal: AbortSignal\.timeout\(DOC_READ_TIMEOUT_MS\)/],
    ['composables/useWorkspaceDocs.ts', /const signal = init\.signal \?\? AbortSignal\.timeout\(docFetchTimeoutMs\(init\.method\)\)\n\s*return fetch\([^\n]*\.\.\.init, headers, signal \}\)/],
    ['composables/useDocsReader.ts', /\/v1\/docs\/\$\{path\}`, \{[^}]*signal: AbortSignal\.timeout\(DOC_READ_TIMEOUT_MS\)/],
    ['pages/help/[[page]].vue', /fetch\(path, \{[^}]*signal: AbortSignal\.timeout\(DOC_READ_TIMEOUT_MS\)/],
    /* HUM-10 274e8b18: the status check prompt's Qto doc reads */
    ['utils/ai-prompt-doc.ts', /\/v1\/workspace\/doctree\$\{path\}`, \{[^}]*signal: AbortSignal\.timeout\(DOC_READ_TIMEOUT_MS\) \}\)/],
  ]
  for (const [file, re] of sites) {
    it(`${file} passes a timeout signal to its fetch`, () => {
      const src = readFileSync(join(SRC, file), 'utf8')
      assert.match(src, re)
      assert.match(src, /from '~\/utils\/fetch-timeouts\.mjs'/)
    })
  }

  // Refactor round 6, rows 1 and 2: the hours, own-status, calendar,
  // AI-action and release-notes calls of src/utils
  // (relative import). One assertion per call: its fetch( ... ) init holds
  // `signal:` built from a named budget.
  const utilSites = [
    ['utils/hours-timer.mjs', 'POST /v1/me/hours/timer', /\/v1\/me\/hours\/timer`, \{[^}]*signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\)/],
    ['utils/hours-calendar-api.mjs', 'PUT /v1/me/hours', /\/v1\/me\/hours`, \{[^}]*signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\)/],
    ['utils/hours-team-api.mjs', 'PUT /v1/hours/periods', /\/v1\/hours\/periods`, \{\n(?: {4}[^\n]*\n)*? {4}signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\),\n {2}\}\)/],
    ['utils/hours-team-api.mjs', 'GET /v1/hours/export', /hoursExportPath\(day, format, final\)\}`, \{[^}]*\}\), signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\) \}\)/],
    ['utils/human-status.mjs', 'PUT / DELETE /v1/me/status', /\/v1\/me\/status\$\{[^\n]*`, \{[^}]*signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\)/],
    ['utils/human-status.mjs', 'GET /v1/me/status', /\/v1\/me\/status`, \{ credentials: api\.credentials, headers, signal: AbortSignal\.timeout\(HUB_READ_TIMEOUT_MS\) \}/],
    // Refactor round 6, row 2: the calendar, AI-action and release-notes calls.
    ['utils/calendar-events-api.mjs', 'PATCH / DELETE / POST restore /v1/calendar/events', /\$\{path\}`, \{\n[^\n]*body: body \? JSON\.stringify\(body\) : undefined,\n {4}signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\),\n {2}\}\)/],
    ['utils/calendar-events-api.mjs', 'GET /v1/calendar/trash', /\/v1\/calendar\/trash`, \{[^}]*signal: AbortSignal\.timeout\(HUB_READ_TIMEOUT_MS\) \}\)/],
    ['utils/msg-ai-actions.mjs', 'POST /v1/calendar/events', /\/v1\/calendar\/events`, \{\n[^\n]*body: JSON\.stringify\(body\),\n {4}signal: AbortSignal\.timeout\(HUB_WRITE_TIMEOUT_MS\),\n {2}\}\)/],
    ['utils/release-notes-api.mjs', 'GET /v1/release-notes', /fetch\(`\$\{api\.base\}\$\{path\}`, \{[^}]*signal: AbortSignal\.timeout\(HUB_READ_TIMEOUT_MS\) \}\)/],
  ]
  for (const [file, call, re] of utilSites) {
    it(`${file} ${call} passes a timeout signal to its fetch`, () => {
      const src = readFileSync(join(SRC, file), 'utf8')
      assert.match(src, re)
      assert.match(src, /from '\.\/fetch-timeouts\.mjs'/)
    })
  }
})
