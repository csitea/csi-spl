// Perf round 21, row 02: the error journal's display half leaves the entry.
//
// errorJournal.mjs is in the entry chunk (noteError runs on every page), and
// it used to re-export the panel's grouping, collapse, summary and clipboard
// functions from error-journal-format.mjs, so they rode every first load
// although only the lazy DebugPanel.vue calls them. They live in
// error-journal-view.mjs now, which DebugPanel.vue and the unit tests import
// by path. The record-time redaction (redactText / redactPath / redactUrl)
// and ageParts stay where they were.
//
// Run: node tests/unit/error-journal-view-lazy.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const path = (rel) => fileURLToPath(new URL(rel, import.meta.url))
const read = (rel) => (existsSync(path(rel)) ? readFileSync(path(rel), 'utf8') : '')
const exportsOf = (src) => [...src.matchAll(/^export (?:async )?(?:const|function) (\w+)/gm)].map((m) => m[1])
const defines = (src, name) => new RegExp(`^(?:export )?(?:async )?(?:const|function) ${name}\\b`, 'm').test(src)
const names = (src, name) => new RegExp(`(?<![.\\w'])${name}\\b`).test(src)

const VIEW_EXPORTS = ['formatRecords', 'groupByOrigin', 'shouldCollapseOnRouteChange', 'summariseRecord']
const VIEW_HELPERS = ['RECENT_ERROR_MS', 'isSameRoute', 'normaliseRoute']

const journal = read('../../src/composables/errorJournal.mjs')
const format = read('../../src/utils/error-journal-format.mjs')
const view = read('../../src/utils/error-journal-view.mjs')

describe('the error journal view half is out of the entry (p21-02)', () => {
  it('errorJournal.mjs names none of the view exports', () => {
    assert.match(journal, /export function noteError\b/, 'control: errorJournal.mjs was read')
    for (const name of VIEW_EXPORTS) assert.ok(!names(journal, name), `errorJournal.mjs names ${name}`)
  })

  it('error-journal-format.mjs defines none of the moved names', () => {
    assert.ok(defines(format, 'redactText'), 'control: error-journal-format.mjs was read')
    for (const name of [...VIEW_EXPORTS, ...VIEW_HELPERS]) {
      assert.ok(!defines(format, name), `error-journal-format.mjs defines ${name}`)
    }
  })

  it('error-journal-view.mjs exports exactly the moved list and keeps the helpers private', () => {
    assert.deepEqual(exportsOf(view).sort(), VIEW_EXPORTS)
    for (const name of VIEW_HELPERS) assert.ok(defines(view, name) && !exportsOf(view).includes(name), name)
  })

  it('DebugPanel.vue reads the view half by path, not through errorJournal.mjs', () => {
    const panel = read('../../src/components/common/DebugPanel.vue')
    assert.match(panel, /from '~\/utils\/error-journal-view\.mjs'/)
  })
})
