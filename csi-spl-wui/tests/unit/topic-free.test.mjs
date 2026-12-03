// Spec 186 7.1.9 (SPL-7064): Free up resources and Close lanes on a topic
// card's menu (topic-free.mjs, msg-menu.mjs); Close and Discard after them.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { CLOSE_ACT, FREE_SCOPE, closeMenuItems, freeMenuItems, withFreeItems } from '../../src/utils/topic-free.mjs'
import { bulkFreeDoneKey, closeDoneKey, freeDoneKey, freeErrorKey } from '../../src/utils/topic-free-notice.mjs'
import { PAUSE_WHY } from '../../src/utils/topic-pause.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'

/* the card menu as MessageMenu.vue builds it */
const menu = (o) => withFreeItems(msgMenuItems(o), o.pause)

describe('the card menu offers Free up resources and Close lanes', () => {
  it('both after Pause agents on a live topic, none while paused', () => {
    const live = menu({ loops: true, pause: { paused: false, allowed: true } }).map((i) => i.id)
    assert.deepEqual(live.slice(live.indexOf('topic-pause'), live.indexOf('topic-pause') + 3), ['topic-pause', 'topic-free', 'topic-close-lanes'])
    const held = menu({ loops: true, pause: { paused: true, allowed: true } }).map((i) => i.id)
    assert.equal(held.some((id) => id === 'topic-free' || id === 'topic-close-lanes'), false, held.join(','))
  })
  it('disabled with the pause reason for a viewer the setting does not allow, never hidden', () => {
    for (const it of freeMenuItems(false, false)) assert.deepEqual([it.disabled, it.hintKey], [true, PAUSE_WHY])
  })
  it('not on the phone sheet, nor on a line without `pause`', () => {
    assert.equal(menu({ touch: true, pause: { paused: false, allowed: true } }).some((i) => i.id === 'topic-free'), false)
    assert.equal(menu({}).some((i) => i.id === 'topic-free'), false)
  })
  it('each entry names its scope, and a done request its line', () => {
    assert.deepEqual(FREE_SCOPE, { 'topic-free': 'all', 'topic-close-lanes': 'lanes' })
    assert.equal(freeDoneKey('all'), 'topic.free.freed')
    assert.equal(freeDoneKey('lanes'), 'topic.free.lanes_closed')
  })
  it('the hub refusals name their reason', () => {
    assert.equal(freeErrorKey({ token: 'not_allowed' }), 'topic.free.err.not_allowed')
    assert.equal(freeErrorKey({ token: 'topic_archived' }), 'topic.free.err.archived')
    assert.equal(freeErrorKey({ token: 'lobby_task' }), 'topic.free.err.lobby')
    assert.equal(freeErrorKey({ token: 'topic_paused' }), 'topic.free.err.paused')
    assert.equal(freeErrorKey(new Error('x')), 'topic.free.err.failed')
  })
})

describe('the card menu offers Close and Discard (spec 186 7.1.9 definitions 3-4)', () => {
  it('after Close lanes on a live topic, and alone while paused (the archive lifts the pause)', () => {
    const live = menu({ loops: true, pause: { paused: false, allowed: true } }).map((i) => i.id)
    const at = live.indexOf('topic-close-lanes')
    assert.deepEqual(live.slice(at, at + 3), ['topic-close-lanes', 'topic-close', 'topic-discard'])
    const held = menu({ loops: true, pause: { paused: true, allowed: true } }).map((i) => i.id)
    const p = held.indexOf('topic-resume')
    assert.deepEqual(held.slice(p, p + 4), ['topic-resume', 'topic-close', 'topic-discard', 'topic-loops'])
    assert.deepEqual(live.slice(live.indexOf('topic-pause'), live.indexOf('topic-loops') + 1), ['topic-pause', 'topic-free', 'topic-close-lanes', 'topic-close', 'topic-discard', 'topic-loops'])
  })
  it('never in the shortcuts or the palette: msgMenuItems alone has none of them', () => {
    const ids = msgMenuItems({ loops: true, pause: { paused: false, allowed: true } }).map((i) => i.id)
    assert.equal(ids.some((id) => ['topic-free', 'topic-close-lanes', 'topic-close', 'topic-discard'].includes(id)), false, ids.join(','))
  })
  it('disabled with the pause reason for a viewer the setting does not allow, never hidden', () => {
    const items = closeMenuItems(false)
    assert.equal(items.length, 2)
    for (const it of items) assert.deepEqual([it.disabled, it.hintKey], [true, PAUSE_WHY])
  })
  it('each entry names its act, a done one its line, an issue topic its refusal', () => {
    assert.deepEqual(CLOSE_ACT, { 'topic-close': 'close', 'topic-discard': 'discard' })
    assert.equal(closeDoneKey('close'), 'topic.free.closed')
    assert.equal(closeDoneKey('discard'), 'topic.free.discarded')
    assert.equal(closeDoneKey('close', true), 'topic_select.bulk.closed')
    assert.equal(closeDoneKey('discard', true), 'topic_select.bulk.discarded')
    assert.equal(freeErrorKey({ token: 'issue_topic' }), 'topic.free.err.issue_topic')
    assert.equal(bulkFreeDoneKey('all'), 'topic_select.bulk.freed')
    assert.equal(bulkFreeDoneKey('lanes'), 'topic_select.bulk.lanes_closed')
  })
})
