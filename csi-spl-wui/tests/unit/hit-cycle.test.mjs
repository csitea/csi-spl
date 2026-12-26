// Spec 209 row W3 (SPL-8768): the walk the search panel and the hits of a view
// share (composables/useHitCycle.ts). A click previews at once, a key step
// once it rests, Enter / Open opens; a phone's tap opens and its keys do nothing.
// RED CONTROLS: preview in onCycle without the timer and "a fast walk" fails;
// drop the activeKey check and "a walk that moved on" fails.
//
// Run: node tests/unit/hit-cycle.test.mjs
import { beforeEach, describe, it, mock } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { effectScope } from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const { useHitCycle, CYCLE_REST_MS } = await importTsStubbed('src/composables/useHitCycle.ts', {})
const read = (rel) => readFileSync(new URL('../../src/' + rel, import.meta.url), 'utf8')

describe('useHitCycle', () => {
  let calls, active, phone, scope, c
  beforeEach((t) => {
    mock.timers.reset()
    mock.timers.enable({ apis: ['setTimeout'] })
    calls = []
    active = ''
    phone = false
    scope = effectScope()
    const log = (name) => (row) => calls.push(name + ' ' + row.key)
    c = scope.run(() => useHitCycle({
      rowOf: (key) => (key === 'gone' ? undefined : { key }), activeKey: () => active, isMobile: () => phone,
      preview: log('preview'), commit: log('commit'), tap: log('tap'),
    }))
  })
  const step = (key) => { active = key; c.onCycle(key) }

  it('a click previews at once, and once', () => {
    step('a')
    c.onOpen('a')
    mock.timers.tick(CYCLE_REST_MS * 2)
    assert.deepEqual(calls, ['preview a'])
  })
  it('a fast walk previews only the hit it rests on, after 180 ms', () => {
    assert.equal(CYCLE_REST_MS, 180)
    for (const k of ['a', 'b', 'c']) { step(k); mock.timers.tick(100) }
    assert.deepEqual(calls, [])
    mock.timers.tick(80)
    assert.deepEqual(calls, ['preview c'])
  })
  it('a walk that moved on without a step, or a hit no longer listed, previews nothing', () => {
    step('a')
    active = 'z'
    mock.timers.tick(CYCLE_REST_MS)
    step('gone')
    mock.timers.tick(CYCLE_REST_MS)
    c.onOpen('gone')
    c.onCommit('gone')
    assert.deepEqual(calls, [])
  })
  it('Enter opens, and the resting preview does not follow it', () => {
    step('a')
    c.onCommit('a')
    mock.timers.tick(CYCLE_REST_MS)
    assert.deepEqual(calls, ['commit a'])
  })
  it('a phone: a tap opens over the list, a key step previews nothing', () => {
    phone = true
    step('a')
    mock.timers.tick(CYCLE_REST_MS)
    c.onOpen('a')
    assert.deepEqual(calls, ['tap a'])
  })
  it('a list that goes away previews nothing', () => {
    step('a')
    scope.stop()
    mock.timers.tick(CYCLE_REST_MS)
    assert.deepEqual(calls, [])
  })
  it('both lists use it, neither keeps a timer of its own', () => {
    for (const f of ['components/SearchSidePanel.vue', 'components/ViewHitList.vue']) {
      assert.match(read(f), /useHitCycle<SearchRow>\(/, f)
      assert.doesNotMatch(read(f), /cycleTimer|CYCLE_REST_MS/, f)
      assert.match(read(f), /mode="search"/, f)
    }
  })
})
