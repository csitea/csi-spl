// SPL-2267 Gate B (owner HUM-10, t1 1f583d2a: "no hardcoding in the UI for
// text which should be part of the translation set"). Per file under src/, the
// hard-coded user-visible strings (template text, static title/placeholder/
// aria-label/alt/label, literal alert/confirm/prompt messages) must not exceed
// i18n/i18n-raw-text-baseline.json. A ratchet: refactor lanes move strings
// into the translation set and lower it; a new literal is red. A text that is
// a code (a command, an env var, a format, a product, file, channel or branch
// name) is skipped when it is a key of i18n/i18n-raw-text-keep.json, with its
// reason (SPL-7623). Scanner: src/node/i18n/i18n-gates.mjs.
//
// Run: node tests/unit/i18n-no-raw-text.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  RAW_TEXT_BASELINE, RAW_TEXT_KEEP, overBaseline, rawTextHits, rawTextKeep, rawTextScan,
  scriptHits, staleBaseline, templateHits,
} from '../../src/node/i18n/i18n-gates.mjs'

const baseline = JSON.parse(readFileSync(RAW_TEXT_BASELINE, 'utf8'))
const scan = rawTextScan()

describe('hard-coded UI text (ratchet)', () => {
  it('no file holds more hard-coded strings than its baseline', () => {
    const over = overBaseline(Object.fromEntries(Object.entries(scan).map(([f, h]) => [f, h.length])), baseline)
    assert.deepEqual(over, [], over.map((o) =>
      `${o.name}: ${o.count} > baseline ${o.baseline}: ${JSON.stringify(scan[o.name])}` +
      ' — use $t(\'key\') with the key in en.json and every locale, never a literal').join('\n'))
  })
  it('no baseline line is above its measured count (stale)', () => {
    const stale = staleBaseline(Object.fromEntries(Object.entries(scan).map(([f, h]) => [f, h.length])), baseline)
    assert.deepEqual(stale, [], stale.map((o) =>
      `${o.name}: measured ${o.count} < baseline ${o.baseline}` +
      ` — lower the line to ${o.count} in i18n/i18n-raw-text-baseline.json, or delete it at 0`).join('\n'))
  })
})

describe('scanner', () => {
  it('red control: a raw "Hello" in a template is a hit', () => {
    assert.deepEqual(templateHits('<div class="x">{{ t(\'a\') }}</div>'), [])
    assert.deepEqual(templateHits('<div class="x">Hello</div>'), ['Hello'])
    assert.equal(overBaseline({ 'src/x.vue': 1 }, {}).length, 1)
  })
  it('red control: a baseline line against an empty scan is stale', () => {
    assert.deepEqual(staleBaseline({}, { 'src/x.vue': 1 }), [{ name: 'src/x.vue', count: 0, baseline: 1 }])
    assert.deepEqual(staleBaseline({ 'src/x.vue': 1 }, { 'src/x.vue': 1 }), [])
  })
  it('skips interpolation, comments, bound attrs and operators inside tags', () => {
    assert.deepEqual(templateHits('<!-- Some note --><p v-if="a > b" :title="t(\'k\')">{{ msg }} · {{ n }}</p>'), [])
  })
  it('counts static user-visible attributes', () => {
    assert.deepEqual(templateHits('<button aria-label="Close dialog" title="Close"></button>'), ['Close dialog', 'Close'])
  })
  it('counts a literal message to a browser dialog', () => {
    assert.deepEqual(scriptHits("if (confirm('Delete this topic?')) go()"), ['Delete this topic?'])
    assert.deepEqual(scriptHits("confirm(t('topic.delete'))"), [])
  })
})

describe('keep list (i18n/i18n-raw-text-keep.json)', () => {
  const keepFile = JSON.parse(readFileSync(RAW_TEXT_KEEP, 'utf8'))
  const keep = rawTextKeep()
  it('every entry carries its reason', () => {
    const bare = Object.entries(keepFile).filter(([k, v]) => k !== '_doc' && (typeof v !== 'string' || !v.trim()))
    assert.deepEqual(bare, [], 'give each entry its reason, e.g. "env var name, a code"')
  })
  it('every entry still matches a hard-coded text under src/ (else it is stale)', () => {
    const all = new Set(Object.values(rawTextScan(undefined, new Set())).flat())
    const stale = [...keep].filter((k) => !all.has(k))
    assert.deepEqual(stale, [], `delete the stale entries from i18n/i18n-raw-text-keep.json: ${JSON.stringify(stale)}`)
  })
  it('red control: a kept code is skipped, a sentence is still a hit', () => {
    const dir = mkdtempSync(join(tmpdir(), 'i18n-raw-'))
    try {
      const f = join(dir, 'Fixture.vue')
      writeFileSync(f, '<template>\n  <div><code>spool-hub</code><p>Save the file</p></div>\n</template>\n')
      assert.deepEqual(rawTextHits(f), ['spool-hub', 'Save the file'])
      assert.deepEqual(rawTextHits(f, keep), ['Save the file'])
    } finally {
      rmSync(dir, { recursive: true, force: true })
    }
  })
})
