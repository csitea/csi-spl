// Spec 182 v0.18 (SPL-7654): silent discussion loops — form state, request body
// (silent on/off + clear on edit), outcome key mapping, mock store, and 0 B on
// the first screen (TopicLoopsDialog + TopicLoopRuns kept out of core i18n).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { emptyLoopForm, loopBody, loopForm } from '../../src/utils/topic-loops.mjs'
import { mockAddTopicLoop, mockEditTopicLoop, mockTopicLoopRuns } from '../../src/utils/spool-client-mock.mjs'
import { SRC, LOCALES_DIR, firstScreenFiles, keysNamedBy } from '../../src/node/i18n/split-catalogue.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')

describe('silent loop form and request body (SPL-7654)', () => {
  it('defaults silent to false and omits silent from body for plain loops', () => {
    const f = emptyLoopForm('UTC')
    assert.equal(f.silent, false)
    assert.equal(f.hadSilent, false)
    f.prompt = 'check status'
    f.trigger = 'every_hour'
    const body = loopBody(f)
    assert.equal('silent' in body, false)
  })

  it('sends silent: true when checked on any trigger', () => {
    const f = emptyLoopForm('UTC')
    f.prompt = 'quiet ping'
    f.trigger = 'every_n_minutes'
    f.interval = 30
    f.silent = true
    assert.equal(loopBody(f).silent, true)
  })

  it('sends silent: false when turning off a previously silent loop on edit', () => {
    const f = loopForm({ prompt: 'quiet ping', triggers: ['every_hour'], silent: true }, 'UTC')
    assert.equal(f.silent, true)
    assert.equal(f.hadSilent, true)
    f.silent = false
    assert.equal(loopBody(f).silent, false)
  })

  it('all five silent run outcome keys exist in en.json under feed.loop_silent', () => {
    const en = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
    for (const o of ['ok', 'failed', 'running', 'no_reply', 'no_target']) {
      assert.equal(typeof en.feed.loop_silent['run_outcome_' + o], 'string', o)
    }
  })

  it('mock client persists silent flag and lists silent runs', () => {
    const state = { me: { id: 'HUM-1' }, loops: {}, loopRuns: {} }
    const added = mockAddTopicLoop(state, 't1', { prompt: 'ping', triggers: ['every_hour'], silent: true })
    assert.equal(added.silent, true)
    state.loopRuns[added.loop_id] = [
      { run_id: 'r1', agent_id: 'CLE-07', prompt_msg_id: 'p1', started_at: '2026-12-10T10:00:00Z', outcome: 'ok', shown: false, prompt_text: 'ping', reply_text: 'ok' },
    ]
    const got = mockTopicLoopRuns(state, 't1', added.loop_id)
    assert.equal(got.runs.length, 1)
    assert.equal(got.runs[0].outcome, 'ok')
    const edited = mockEditTopicLoop(state, 't1', added.loop_id, { silent: false })
    assert.equal('silent' in edited, false)
  })
})

describe('silent loop 0 B first-screen guard (SPL-7654)', () => {
  it('keeps TopicLoopsDialog, TopicLoopRuns, and silent keys out of the first-screen core catalogue', () => {
    const files = firstScreenFiles()
    const reached = new Set([...files].map((f) => relative(SRC, f)))
    assert.equal(reached.has('components/TopicLoopsDialog.vue'), false)
    assert.equal(reached.has('components/TopicLoopRuns.vue'), false)
    const en = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
    const core = keysNamedBy(files, en)
    for (const k of ['feed.loop_silent.silent', 'feed.loop_silent.runs_title', 'feed.loop_silent.run_outcome_failed']) {
      assert.equal(core.has(k), false, `${k} leaked into first-screen core catalogue`)
    }
  })

  it('every key used in TopicLoopRuns.vue exists in en.json', () => {
    const src = readFileSync(join(WUI, 'src/components/TopicLoopRuns.vue'), 'utf8')
    const en = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
    const keys = new Set([...src.matchAll(/'feed\.loop_silent\.([a-z_]+)'/g)].map((m) => m[1]))
    assert.ok(keys.size >= 5)
    for (const k of keys) assert.equal(typeof en.feed.loop_silent[k], 'string', k)
  })
})
