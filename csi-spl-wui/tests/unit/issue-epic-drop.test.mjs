// SPL-8738 (owner HUM-10, t1 4fc6ac7a msg 17ef396e): an issue row dragged
// from the Issues list onto an epic / feature row of the Epics panel joins
// that epic. The drop logic (src/utils/issue-epic-drop.ts), without a browser.
// Run: node tests/unit/issue-epic-drop.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'
const { canDragToEpic, epicDropPatch } = await importTs('src/utils/issue-epic-drop.ts')

const issue = (o = {}) => ({ key: 'SPL-7', kind: 'issue', level: 2, epic: '', archived_at: null, ...o })

describe('canDragToEpic', () => {
  it('a live level-2 issue drags, with or without an epic', () => {
    assert.equal(canDragToEpic(issue()), true)
    assert.equal(canDragToEpic(issue({ epic: 'SPL-1' })), true)
  })
  it('an epic, a feature, a subtask, an archived row or nothing does not', () => {
    assert.equal(canDragToEpic(issue({ kind: 'epic', level: 1 })), false)
    assert.equal(canDragToEpic(issue({ kind: 'feature', level: 1 })), false)
    assert.equal(canDragToEpic(issue({ kind: 'subtask', level: 3 })), false)
    assert.equal(canDragToEpic(issue({ archived_at: '2026-12-20T00:00:00Z' })), false)
    assert.equal(canDragToEpic(null), false)
    assert.equal(canDragToEpic(issue({ key: '' })), false)
  })
})

describe('epicDropPatch', () => {
  it('a drop on another epic or a feature saves the picker body: parent = that key', () => {
    assert.deepEqual(epicDropPatch(issue(), 'SPL-1'), { parent: 'SPL-1' })
    assert.deepEqual(epicDropPatch(issue({ epic: 'SPL-1' }), 'SPL-2'), { parent: 'SPL-2' })
    assert.deepEqual(epicDropPatch(issue(), ' spl-3 '), { parent: 'SPL-3' })
  })
  it('a drop on the epic it already has is a no-op', () => {
    assert.equal(epicDropPatch(issue({ epic: 'SPL-1' }), 'SPL-1'), null)
    assert.equal(epicDropPatch(issue({ epic: 'spl-1' }), 'SPL-1'), null)
  })
  it('no epic key, a drop on itself, or a row that cannot move is a no-op', () => {
    assert.equal(epicDropPatch(issue(), ''), null)
    assert.equal(epicDropPatch(issue({ key: 'SPL-1' }), 'SPL-1'), null)
    assert.equal(epicDropPatch(issue({ kind: 'subtask', level: 3 }), 'SPL-1'), null)
    assert.equal(epicDropPatch(issue({ kind: 'epic', level: 1 }), 'SPL-2'), null)
    assert.equal(epicDropPatch(issue({ archived_at: '2026-12-20T00:00:00Z' }), 'SPL-1'), null)
    assert.equal(epicDropPatch(undefined, 'SPL-1'), null)
  })
})
