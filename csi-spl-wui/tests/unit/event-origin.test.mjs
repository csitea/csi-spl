// Spec 162 B8 (E6, C27; SPL-6766): the Origin cell of Monitoring -> Events.
// A Workspace or System row links its topic, issue or message's topic; a
// Mine row's route links a topic (/t/<uuid>) or an issue (/issues/<KEY>);
// anything else (/settings) is the plain component text, never a link.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'

import { eventOrigin, eventOriginText, mineOrigin } from '../../src/utils/event-origin.mjs'

const UUID = '0b4e7c1a-2d3f-4a5b-8c6d-7e8f9a0b1c2d'

describe('event-origin: C27, a Mine row from its route', () => {
  it('/t/<uuid> is a topic link', () => {
    assert.deepEqual(mineOrigin({ route: '/t/' + UUID, source: 'wui' }), { kind: 'topic', ref: UUID, to: '/t/' + UUID })
  })
  it('a locale prefix is dropped: /fi/t/<uuid> is the same topic', () => {
    assert.equal(mineOrigin({ route: '/fi/t/' + UUID }).to, '/t/' + UUID)
  })
  it('/issues/SPL-12 is an issue link to the Issues sheet', () => {
    assert.deepEqual(mineOrigin({ route: '/issues/SPL-12', source: 'wui' }), { kind: 'issue', ref: 'SPL-12', to: '/issues?issue=SPL-12' })
  })
  it('/settings is plain component text, the row source, never a link', () => {
    const o = mineOrigin({ route: '/settings', source: 'wui' })
    assert.deepEqual(o, { kind: 'component', ref: 'wui', to: '' })
  })
  it('a redacted topic route (/t/<redacted:blob>) links nothing', () => {
    assert.equal(mineOrigin({ route: '/t/<redacted:blob>', source: 'api' }).to, '')
  })
  it('no source: the route itself is the component text', () => {
    assert.deepEqual(mineOrigin({ route: '/settings' }), { kind: 'component', ref: '/settings', to: '' })
  })
  it('a deeper path is no topic: /t/<uuid>/x is the component', () => {
    assert.equal(mineOrigin({ route: '/t/' + UUID + '/x', source: 'wui' }).kind, 'component')
  })
  it('nothing at all is no origin', () => {
    assert.deepEqual(mineOrigin({}), { kind: '', ref: '', to: '' })
    assert.deepEqual(mineOrigin(null), { kind: '', ref: '', to: '' })
  })
})

describe('event-origin: a Workspace or System row', () => {
  it('topic links /t/<task>, any task id', () => {
    assert.equal(eventOrigin('topic', 'dispatch-s162-b8').to, '/t/dispatch-s162-b8')
  })
  it('issue links only a real key', () => {
    assert.equal(eventOrigin('issue', 'SPL-6766').to, '/issues?issue=SPL-6766')
    assert.equal(eventOrigin('issue', 'not a key').to, '')
  })
  it('msg links its topic with the message focused only when the topic is known', () => {
    assert.equal(eventOrigin('msg', UUID + '/m-1').to, '/t/' + UUID + '#m-1')
    assert.equal(eventOrigin('msg', 'm-1').to, '')
  })
  it('component is always plain text', () => {
    assert.deepEqual(eventOrigin('component', 'lease/main/orchestrator'), { kind: 'component', ref: 'lease/main/orchestrator', to: '' })
    assert.equal(eventOrigin('component', '/settings').to, '')
  })
  it('an unknown kind or a blank ref is no origin', () => {
    assert.equal(eventOrigin('box', 'x').kind, '')
    assert.equal(eventOrigin('topic', '  ').kind, '')
  })
  it('the filter text names the kind and the ref', () => {
    assert.equal(eventOriginText(eventOrigin('issue', 'SPL-1')), 'issue SPL-1')
    assert.equal(eventOriginText(eventOrigin('', '')), '')
  })
})
