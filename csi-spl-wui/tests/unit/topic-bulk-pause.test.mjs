// SPL-8280 (owner HUM-10, csitea 410b14d2, msg 998212aa; spec 179 6.3): the
// topic selection bar's Pause / Resume. The single button's rules hold per
// ticked topic, and a topic it would not offer is skipped and counted,
// never a failure: the lobby task, an archived topic (R7 W1, W2 of
// SPL-6969), a topic already in the wanted state, one the archive setting
// does not let the viewer pause (3.1). The button reads Resume only while
// every ticked topic is paused. Every new key is in every locale.
// Run: node tests/unit/topic-bulk-pause.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { bulkPauseMode, bulkPauseSkip, bulkPauseSkipError } from '../../src/utils/topic-pause.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const LOBBY = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const live = { taskId: TASK, lobbyTaskId: LOBBY, archivedAt: '', paused: false, allowed: true, pausing: true }

describe('bulkPauseSkip: which ticked topic Pause leaves as it is', () => {
  it('a live topic the viewer may pause is paused', () => {
    assert.equal(bulkPauseSkip(live), '')
  })
  it('the lobby task is skipped (409 lobby_task, R7 W1)', () => {
    assert.equal(bulkPauseSkip({ ...live, taskId: LOBBY }), 'lobby_task')
  })
  it('an archived topic is skipped (409 topic_archived, R7 W2)', () => {
    assert.equal(bulkPauseSkip({ ...live, archivedAt: '2026-12-16T18:00:00Z' }), 'topic_archived')
  })
  it('an already paused topic is skipped', () => {
    assert.equal(bulkPauseSkip({ ...live, paused: true }), 'paused')
  })
  it('a topic the archive setting does not let the viewer pause is skipped (3.1)', () => {
    assert.equal(bulkPauseSkip({ ...live, allowed: false }), 'not_allowed')
  })
  it('no task id: skipped', () => {
    assert.equal(bulkPauseSkip({ ...live, taskId: '' }), 'no_task')
  })
  it('Resume mirrors it: a paused topic is resumed, a live one skipped', () => {
    assert.equal(bulkPauseSkip({ ...live, pausing: false, paused: true }), '')
    assert.equal(bulkPauseSkip({ ...live, pausing: false, paused: false }), 'live')
    assert.equal(bulkPauseSkip({ ...live, pausing: false, paused: true, allowed: false }), 'not_allowed')
    assert.equal(bulkPauseSkip({ ...live, pausing: false, paused: true, taskId: LOBBY }), 'lobby_task')
  })
})

describe('bulkPauseMode: Resume only while every ticked topic is paused', () => {
  it('reads Pause with one live topic among them, or none ticked', () => {
    assert.equal(bulkPauseMode([true, false]), 'pause')
    assert.equal(bulkPauseMode([false]), 'pause')
    assert.equal(bulkPauseMode([]), 'pause')
  })
  it('reads Resume when all are paused', () => {
    assert.equal(bulkPauseMode([true, true]), 'resume')
  })
})

describe('bulkPauseSkipError: the hub\'s always-refusals count as skips', () => {
  it('409 lobby_task and topic_archived skip; 403 not_allowed and others fail', () => {
    assert.equal(bulkPauseSkipError({ token: 'lobby_task' }), true)
    assert.equal(bulkPauseSkipError({ token: 'topic_archived' }), true)
    assert.equal(bulkPauseSkipError({ token: 'not_allowed' }), false)
    assert.equal(bulkPauseSkipError(new Error('x')), false)
    assert.equal(bulkPauseSkipError(null), false)
  })
})

describe('the bar registers Pause after Archive, and its keys are in every locale', () => {
  it('useTopicBulkActions registers useTopicBulkPause right after Archive', () => {
    const src = readFileSync(join(WUI, 'src/composables/useTopicBulkActions.ts'), 'utf8')
    const archive = src.indexOf("registerAction({ id: 'archive'")
    const pause = src.indexOf('registerAction(useTopicBulkPause(api))')
    const copy = src.indexOf("registerAction({ id: 'copy-link'")
    assert.ok(archive > 0 && archive < pause && pause < copy, { archive, pause, copy })
  })
  it('topic_select.bulk.{pause,resume,paused,resumed,skipped} in all 19 locales', () => {
    const dir = join(WUI, 'i18n/locales')
    const files = readdirSync(dir).filter((f) => f.endsWith('.json'))
    assert.equal(files.length, 19)
    for (const f of files) {
      const b = JSON.parse(readFileSync(join(dir, f), 'utf8')).topic_select.bulk
      for (const k of ['pause', 'resume', 'paused', 'resumed', 'skipped']) assert.ok(typeof b[k] === 'string' && b[k], `${f} ${k}`)
      for (const k of ['paused', 'resumed']) assert.ok(b[k].includes('{done}') && b[k].includes('{total}'), `${f} ${k}`)
      assert.ok(b.skipped.includes('{count}'), `${f} skipped`)
    }
  })
})
