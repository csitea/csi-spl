// SPL-10430 (owner, t1 topic ca30bb92): "after the discussion has been
// archived, this swipe, the data for whether or not a message is hidden,
// should be removed from the cache". What the clean-up reads from a frame,
// and when the marks go: never while an Undo may still come.
//
// Run: node --test tests/unit/hidden-cards-sweep.test.mjs
import { before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import * as hiddenCards from '../../src/utils/hidden-cards.mjs'
import { topicFrameRows } from '../../src/utils/topic-archive.mjs'

let mod
before(async () => {
  mod = await importTsStubbed('src/utils/hidden-cards-sweep.ts', {
    '~/composables/useArchiveUndo': { useArchiveUndo: () => ({}) },
    '~/composables/useHiddenCards': { changeHiddenMarks: () => {}, useHiddenMarks: () => ({}) },
    '~/composables/useLive': { useLive: () => ({}) },
    '~/stores/omnibox': { useOmniboxStore: () => ({}) },
    '~/stores/session': { useSessionStore: () => ({}) },
    '~/utils/hidden-cards.mjs': hiddenCards,
    '~/utils/topic-archive.mjs': { topicFrameRows },
    '~/utils/undo-timer': { UNDO_TOUCH_MIN_MS: 6000 },
  })
})

/** a sweep over the marks of t1, t2 and t3, with a clock that `pass` runs out */
function sweep() {
  const held = new Set(['t1', 't2', 't3'])
  const timers = new Map()
  let n = 0
  const at = { undo: false }
  const s = mod.createSweep({
    has: (of) => of.some((d) => held.has(d)),
    drop: (of) => of.forEach((d) => held.delete(d)),
    undoOpen: () => at.undo,
    set: (fn) => { timers.set(++n, fn); return n },
    clear: (id) => timers.delete(id),
  })
  const pass = () => { for (const [id, fn] of [...timers]) { timers.delete(id); fn() } }
  return { s, at, pass, timers, left: () => [...held].join() }
}

describe('archiveNews', () => {
  const at = { lobby: 'lobby', tenant: 't1' }
  it('a topic frame names its card and its task, never the lobby', () => {
    assert.deepEqual(mod.archiveNews({ type: 'topic_archived', archived: true, task_id: 'T', msg_id: 'M' }, at), { of: ['T', 'M'], archived: true })
    assert.deepEqual(mod.archiveNews({ type: 'topic_archived', archived: false, task_id: 'lobby', msg_id: 'M' }, at), { of: ['M'], archived: false })
    assert.deepEqual(mod.archiveNews({ type: 'topic_deleted', task_id: 'T', task_ids: ['U'] }, at), { of: ['T', 'U'], archived: true })
  })
  it('an issue frame names its discussion, its key and the issues that went with it', () => {
    const f = { type: 'issue', op: 'archive', issue: { key: 'SPL-1', task_id: 'T' }, descendants: ['SPL-2'] }
    assert.deepEqual(mod.archiveNews(f, at), { of: ['T', 't1/SPL-1', 't1/SPL-2'], archived: true })
    assert.equal(mod.archiveNews({ ...f, op: 'create' }, at).archived, false)
  })
  it('control: an issue that only changed, and any other frame, say nothing', () => {
    assert.equal(mod.archiveNews({ type: 'issue', op: 'update', issue: { key: 'SPL-1' } }, at), null)
    assert.equal(mod.archiveNews({ type: 'topic_moved', task_id: 'T' }, at), null)
  })
})

describe('createSweep', () => {
  const gone = { of: ['t1', 'm1'], archived: true }
  it('archived elsewhere: the marks go once an Undo can no longer come', () => {
    const { s, pass, left } = sweep()
    s.news(gone)
    assert.equal(left(), 't1,t2,t3')
    pass()
    assert.equal(left(), 't2,t3')
  })
  it('brought back in time, by any of its names: they stay', () => {
    const { s, pass, left } = sweep()
    s.news(gone)
    s.news({ of: ['m1'], archived: false })
    pass()
    assert.equal(left(), 't1,t2,t3')
  })
  it('archived in this tab: they go with its Undo snackbar, the others still wait', () => {
    const { s, left } = sweep()
    s.news(gone) // the hub's frame may come before the answer
    s.news(gone, true)
    s.news({ of: ['t2'], archived: true })
    s.undoClosed()
    assert.equal(left(), 't2,t3')
  })
  it('a snackbar held open keeps them', () => {
    const { s, at, pass, left } = sweep()
    s.news(gone)
    at.undo = true
    pass()
    assert.equal(left(), 't1,t2,t3')
    at.undo = false
    pass()
    assert.equal(left(), 't2,t3')
  })
  it('the page closes: they go now', () => {
    const { s, left, timers } = sweep()
    s.news(gone)
    s.flush()
    assert.equal(left(), 't2,t3')
    assert.equal(timers.size, 0)
  })
  it('read as archived: they go at once, but not under an Undo', () => {
    const { s, left } = sweep()
    s.news(gone)
    s.seen(['t1', 't3'])
    assert.equal(left(), 't1,t2')
  })
  it('control: no mark of it, no timer', () => {
    const { s, timers } = sweep()
    s.news({ of: ['other'], archived: true })
    assert.equal(timers.size, 0)
  })
})
