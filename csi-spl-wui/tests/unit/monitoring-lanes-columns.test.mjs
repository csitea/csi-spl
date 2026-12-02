// Spec 153 3.36 (SPL-6996; owner HUM-10, t1 5b4dde68, msgs d9cca925,
// 7e138740 and 53805809: "the workspace should be the first col", "use the
// \"pos\" in the col name only", "the scope column should be at the end"):
// the Lanes sheet's column order and the Position header's short word.
// RED CONTROL (base 340f177e8): LANE_SHEET_COLUMNS starts with agent and
// ends with workspace, scope is 7th, and the Position header reads the long
// monitoring.lanes.col_position ("Position"): C199..C201 fail.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { LANE_COLUMNS, LANE_SHEET_COLUMNS, LANES_NO_FILTER } from '../../src/utils/monitoring-lanes.mjs'

const LOCALES = fileURLToPath(new URL('../../i18n/locales/', import.meta.url))
const at = (obj, key) => key.split('.').reduce((o, k) => (o == null ? undefined : o[k]), obj)
const POS = LANE_SHEET_COLUMNS.find((c) => c.col === 'position')

describe('Lanes columns (spec 153 3.36, SPL-6996)', () => {
  it('C199: Workspace is the first column and Scope the last; the others keep their order', () => {
    assert.deepEqual(LANE_COLUMNS, ['workspace', 'agent', 'box', 'priority', 'vendor', 'state', 'position', 'topic', 'issues', 'origin', 'landed', 'release', 'updated', 'active', 'scope'])
    assert.deepEqual(Object.keys(LANES_NO_FILTER), LANE_COLUMNS, 'one filter per column, in the same order')
  })

  it('C200: Workspace still filters by a choice (its select) and Scope by text', () => {
    assert.equal(LANE_SHEET_COLUMNS[0].kind, 'choice')
    assert.equal(LANE_SHEET_COLUMNS[0].key, 'sidebar.tenant')
    assert.equal(LANE_SHEET_COLUMNS.at(-1).kind, 'text')
    assert.equal(LANE_SHEET_COLUMNS.at(-1).key, 'monitoring.lanes.col_scope')
  })

  it('C201: the Position header reads its short key, "pos" in English, in every locale shorter than or as long as the full word', () => {
    assert.equal(POS.key, 'monitoring.lanes.col_position_short')
    assert.equal(POS.kind, 'text', 'its filter stays a text filter')
    assert.equal(POS.words, 'num')
    for (const f of readdirSync(LOCALES).filter((n) => n.endsWith('.json'))) {
      const d = JSON.parse(readFileSync(LOCALES + f, 'utf8'))
      const short = at(d, POS.key)
      assert.equal(typeof short, 'string', f + ' has ' + POS.key)
      assert.ok(short.length > 0 && short.length <= at(d, 'monitoring.lanes.col_position').length, f + ': ' + short)
      if (f === 'en.json') assert.equal(short, 'pos')
    }
  })
})
