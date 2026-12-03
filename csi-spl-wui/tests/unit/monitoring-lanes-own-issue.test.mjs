// Spec 153 3.39 (SPL-7210; owner HUM-10, csitea topic 283e1d2c: "I cannot
// track who does what"): the Issues cell is what the lane works on. The hub
// sends the lane's own key and, on a reviewer's row, first the issue it
// reviews (review: true). C14f: the mapper keeps the flag, the cell reads
// "review of <key>", a reviewer's pause never holds the author's issue, and
// the review text is a locale key of every locale.
// RED CONTROL (0ed2312ec3): the mapper dropped review, laneIssueText did not
// exist, and laneHoldKeys held the reviewed SPL-7 too.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { fleetLanesOf, laneHoldKeys, laneIssueText } from '../../src/utils/monitoring-lanes.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const t = (key, p) => (key === 'monitoring.lanes.review_of' ? 'review of ' + p.key : key)

describe('C14f: a lane row names its own issue; a reviewer names the issue it reviews', () => {
  const v = fleetLanesOf({ as_of: '2026-12-03T17:00:00Z', fleet: 'main', lanes: [
    { agent_id: 'c-541', agent_box: 'box-a', issues: [{ key: 'SPL-7', status: 'wip', priority: 4 }] },
    { agent_id: 'a-542', agent_box: 'box-a', issues: [{ key: 'SPL-7', status: 'wip', priority: 4, review: true }, { key: 'SPL-9', status: 'wip' }] },
    { agent_id: 'a-543', agent_box: 'box-a', issues: [{ key: 'SPL-8', status: 'wip', review: 'yes' }] },
  ] })
  const [own, rev, odd] = v.lanes

  it('keeps review only when the hub sent true', () => {
    assert.deepEqual(own.issues, [{ key: 'SPL-7', status: 'wip', priority: 4, review: false }])
    assert.deepEqual(rev.issues.map((i) => i.review), [true, false])
    assert.equal(odd.issues[0].review, false)
  })

  it('reads "review of <key>" for the reviewed issue, the key for any other', () => {
    assert.deepEqual(rev.issues.map((i) => laneIssueText(i, t)), ['review of SPL-7', 'SPL-9'])
    assert.equal(laneIssueText(own.issues[0], t), 'SPL-7')
  })

  it('a reviewer pause holds its own issue, never the reviewed one', () => {
    assert.deepEqual(laneHoldKeys(rev), ['SPL-9'])
    assert.deepEqual(laneHoldKeys(own), ['SPL-7'])
  })

  it('every locale has monitoring.lanes.review_of with its {key}', () => {
    const dir = join(WUI, 'i18n/locales')
    for (const f of readdirSync(dir).filter((n) => n.endsWith('.json'))) {
      const s = JSON.parse(readFileSync(join(dir, f), 'utf8')).monitoring.lanes.review_of
      assert.ok(typeof s === 'string' && s.includes('{key}'), f + ': ' + s)
    }
  })
})
