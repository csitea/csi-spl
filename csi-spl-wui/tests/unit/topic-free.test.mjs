// Spec 186 7.1.9 (SPL-7064): Free up resources and Close lanes on a topic
// card's menu (topic-free.mjs, msg-menu.mjs).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { FREE_SCOPE, freeDoneKey, freeErrorKey, freeMenuItems } from '../../src/utils/topic-free.mjs'
import { PAUSE_WHY } from '../../src/utils/topic-pause.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'

describe('the card menu offers Free up resources and Close lanes', () => {
  it('both after Pause agents on a live topic, none while paused', () => {
    const live = msgMenuItems({ loops: true, pause: { paused: false, allowed: true } }).map((i) => i.id)
    assert.deepEqual(live.slice(live.indexOf('topic-pause'), live.indexOf('topic-pause') + 3), ['topic-pause', 'topic-free', 'topic-close-lanes'])
    const held = msgMenuItems({ loops: true, pause: { paused: true, allowed: true } }).map((i) => i.id)
    assert.equal(held.some((id) => id === 'topic-free' || id === 'topic-close-lanes'), false, held.join(','))
  })
  it('disabled with the pause reason for a viewer the setting does not allow, never hidden', () => {
    for (const it of freeMenuItems(false, false)) assert.deepEqual([it.disabled, it.hintKey], [true, PAUSE_WHY])
  })
  it('not on the phone sheet, nor on a line without `pause`', () => {
    assert.equal(msgMenuItems({ touch: true, pause: { paused: false, allowed: true } }).some((i) => i.id === 'topic-free'), false)
    assert.equal(msgMenuItems({}).some((i) => i.id === 'topic-free'), false)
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
