// HUM-10 (owner, t1 topics 6fc56905 / 3e073a95, 2026-10-03): in the topic
// view a reply's swipe LEFT hides it (this device only); a thicker line
// stands where it was and a tap shows it again. The topic starter keeps the
// swipe-left archive and can never be hidden.
//
// Each rule carries a control: the same input with the one fact flipped,
// which must give the other answer - so a rule that always says 'hide' (or
// never does) fails here.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'

import { createSwipe, swipeLeftAction } from '../../src/utils/swipe-archive.mjs'
import {
  HIDDEN_CARDS_KEY,
  HIDDEN_CARDS_MAX,
  HIDDEN_MARKS_KEY,
  adoptHiddenCards,
  collapseHiddenRuns,
  issueMark,
  marksOf,
  readHiddenMarks,
  withHidden,
  withoutDiscussions,
  withoutHidden,
  writeHiddenMarks,
} from '../../src/utils/hidden-cards.mjs'

const reply = { swipeOn: true, starter: false, mayArchive: false, inTopicPane: true }
const opener = { swipeOn: true, starter: true, mayArchive: true, inTopicPane: true }

/** A left swipe past the threshold on a card whose left is `leftDir()`. */
function swipeLeft(leftDir) {
  const log = []
  const s = createSwipe({
    width: () => 360,
    leftDir,
    canRight: () => true,
    onLock: (dir) => log.push(`lock ${dir}`),
    onCommit: (dir) => log.push(`commit ${dir}`),
    onCancel: () => log.push('cancel'),
  })
  s.down({ pointerType: 'touch', clientX: 300, clientY: 100, isPrimary: true })
  s.move({ clientX: 100, clientY: 102 })
  s.up()
  return log
}

describe('swipeLeftAction', () => {
  it('a reply in the topic view: LEFT hides', () => {
    assert.equal(swipeLeftAction(reply), 'hide')
  })
  it('control: the same reply outside the topic view is nothing', () => {
    assert.equal(swipeLeftAction({ ...reply, inTopicPane: false }), null)
  })
  it('control: no swipe at all (desktop, mouse) is nothing', () => {
    assert.equal(swipeLeftAction({ ...reply, swipeOn: false }), null)
  })
  it('the starter: LEFT archives (unchanged)', () => {
    assert.equal(swipeLeftAction(opener), 'archive')
    assert.equal(swipeLeftAction({ ...opener, inTopicPane: false }), 'archive')
  })
  it('control: the starter the viewer may not archive is nothing', () => {
    assert.equal(swipeLeftAction({ ...opener, mayArchive: false }), null)
  })
  it('the starter is never hide, whatever else holds', () => {
    for (const swipeOn of [true, false]) {
      for (const mayArchive of [true, false]) {
        for (const inTopicPane of [true, false]) {
          assert.notEqual(swipeLeftAction({ swipeOn, starter: true, mayArchive, inTopicPane }), 'hide')
        }
      }
    }
  })
  it('SPL-10430 a comment in an open issue: LEFT hides, also one that starts a topic the viewer may archive', () => {
    assert.equal(swipeLeftAction({ ...opener, inIssue: true }), 'hide')
    assert.equal(swipeLeftAction({ ...reply, inTopicPane: false, inIssue: true }), 'hide')
    assert.equal(swipeLeftAction({ ...reply, swipeOn: false, inIssue: true }), null)
  })
  it('control: flipping only `starter` on the same card turns archive-or-nothing into hide', () => {
    assert.equal(swipeLeftAction({ ...opener, mayArchive: false, starter: false }), 'hide')
  })
})

describe('createSwipe with leftDir', () => {
  it('a reply: LEFT past the threshold commits hide', () => {
    assert.deepEqual(swipeLeft(() => swipeLeftAction(reply)), ['lock hide', 'commit hide'])
  })
  it('the starter: LEFT commits archive', () => {
    assert.deepEqual(swipeLeft(() => swipeLeftAction(opener)), ['lock archive', 'commit archive'])
  })
  it('control: a card with no left action never locks', () => {
    assert.deepEqual(swipeLeft(() => null), [])
  })
  it('a hide swipe measures its travel leftwards (dx >= 0), as archive does', () => {
    const seen = []
    const s = createSwipe({ width: () => 360, leftDir: () => 'hide', onMove: (dx, armed, dir) => seen.push([dx, dir]), onCommit: () => {} })
    s.down({ pointerType: 'touch', clientX: 300, clientY: 0 })
    s.move({ clientX: 250, clientY: 0 })
    assert.deepEqual(seen.at(-1), [50, 'hide'])
  })
})

/** an in-memory Storage */
function mem(init = {}) {
  const m = new Map(Object.entries(init))
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => void m.set(k, String(v)),
    removeItem: (k) => void m.delete(k),
    m,
  }
}

const ids = (marks, who) => (marks[who] || []).map((m) => m[0])

describe('hidden-cards store (this browser, per member)', () => {
  it('round-trips each member\'s marks with their discussions; an empty list leaves', () => {
    const s = mem()
    let marks = withHidden({}, 'HUM-1', 'a', ['t1', '', 't1', 't1/SPL-1'])
    marks = withHidden(marks, 'HUM-2', 'b', ['t2'])
    assert.equal(writeHiddenMarks(marks, s), true)
    assert.deepEqual(readHiddenMarks(s), { 'HUM-1': [['a', 't1', 't1/SPL-1']], 'HUM-2': [['b', 't2']] })
    assert.deepEqual(withoutHidden(marks, 'HUM-1', ['a', 'b']), { 'HUM-2': [['b', 't2']] })
  })
  it('works without storage and with garbage in it', () => {
    const bad = { getItem() { throw new Error('denied') }, setItem() { throw new Error('quota') }, removeItem() {} }
    assert.deepEqual(readHiddenMarks(bad), {})
    assert.equal(writeHiddenMarks({ 'HUM-1': [['a']] }, bad), false)
    for (const raw of ['{not json', '[]', '["a"]', 'null', '{"HUM-1":"a"}', '{"HUM-1":[7,"a",[],[3,"a"],{}]}']) {
      assert.deepEqual(readHiddenMarks(mem({ [HIDDEN_MARKS_KEY]: raw })), {}, raw)
    }
  })
  it('hiding again makes it the newest, once; the oldest fall off', () => {
    let marks = withHidden(withHidden(withHidden({}, 'm', 'a'), 'm', 'b'), 'm', 'a', ['t'])
    assert.deepEqual(marks.m, [['b'], ['a', 't']])
    marks = withHidden({ m: Array.from({ length: HIDDEN_CARDS_MAX }, (_, i) => [`m${i}`]) }, 'm', 'new')
    assert.equal(marks.m.length, HIDDEN_CARDS_MAX)
    assert.deepEqual([marks.m[0], marks.m.at(-1)], [['m1'], ['new']])
  })
  it('an archive takes the marks of its discussion, of every member, and no other', () => {
    const marks = { 'HUM-1': [['a', 't1'], ['b', 't2', 't1/SPL-1'], ['old']], 'HUM-2': [['a', 't1']] }
    assert.equal(marksOf(marks, ['t1']), true)
    assert.equal(marksOf(marks, ['a', 'old']), false)
    assert.deepEqual(withoutDiscussions(marks, ['t1']), { 'HUM-1': [['b', 't2', 't1/SPL-1'], ['old']] })
    assert.deepEqual(ids(withoutDiscussions(marks, [issueMark('t1', 'SPL-1')]), 'HUM-1'), ['a', 'old'])
    assert.deepEqual(ids(withoutDiscussions(marks, [issueMark('t2', 'SPL-1')]), 'HUM-1'), ['a', 'b', 'old'])
  })
  it('the old flat list goes to the first member, once, older than what is there', () => {
    const s = mem({ [HIDDEN_CARDS_KEY]: '["a","b"]', [HIDDEN_MARKS_KEY]: '{"HUM-1":[["b","t1"]]}' })
    assert.equal(adoptHiddenCards('', s), false)
    assert.equal(s.m.has(HIDDEN_CARDS_KEY), true)
    assert.equal(adoptHiddenCards('HUM-1', s), true)
    assert.equal(s.m.has(HIDDEN_CARDS_KEY), false)
    assert.deepEqual(readHiddenMarks(s), { 'HUM-1': [['a'], ['b', 't1']] })
    assert.equal(adoptHiddenCards('HUM-2', s), false)
    assert.deepEqual(readHiddenMarks(s)['HUM-2'], undefined)
  })
  it('a full storage keeps the old list for the next time', () => {
    const s = mem({ [HIDDEN_CARDS_KEY]: '["a"]' })
    s.setItem = () => { throw new Error('quota') }
    assert.equal(adoptHiddenCards('HUM-1', s), false)
    assert.equal(s.m.has(HIDDEN_CARDS_KEY), true)
  })
})

describe('collapseHiddenRuns', () => {
  const card = (id) => ({ key: id, msg: { msg_id: id }, i: 0 })
  it('one line per run of consecutive hidden cards, in place', () => {
    const items = [card('a'), card('b'), card('c'), card('d'), card('e')]
    const out = collapseHiddenRuns(items, (id) => id === 'b' || id === 'c' || id === 'e')
    assert.deepEqual(out.map((x) => x.hidden ? `line:${x.hidden.join('+')}` : x.key), ['a', 'line:b+c', 'd', 'line:e'])
  })
  it('control: nothing hidden passes every item through', () => {
    const items = [card('a'), { key: '__new-divider__', divider: true, i: -1 }, card('b')]
    assert.deepEqual(collapseHiddenRuns(items, () => false), items)
  })
  it('a divider between two hidden cards splits them into two lines', () => {
    const items = [card('a'), { key: '__new-divider__', divider: true, i: -1 }, card('b')]
    const out = collapseHiddenRuns(items, () => true)
    assert.deepEqual(out.map((x) => x.hidden ? 'line' : x.key), ['line', '__new-divider__', 'line'])
  })
})
