// Spec 182 section 13 (SPL-9876): the loops file. The export's shape (config
// only, in order, a prompt of several lines a block scalar), and the import's
// check before any write: a valid file, a bad version, a file that is no
// YAML, a bad field, duplicates, more loops than the caller's limit; and the
// run that writes a plan in order.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { loopConfig, loopsFileName, loopsFromYaml, loopsToYaml, planLoopImport, runLoopImport } from '../../src/utils/loops-yaml.mjs'

const run = { loop_id: 'l-1', task_id: 't-1', set_by: 'HUM-1', set_at: '2026-12-30T00:00:00Z', fires_in_hour: 3, idle: '', next_due_at: 'x', state: 'on' }
const PROMPT = '# Daily check\n\n- read: the "log"\n    indented\n\nDone # not a comment'
const LOOPS = [
  { ...run, prompt: PROMPT, triggers: ['every_n_minutes'], interval_min: 30, window_from: '08:00', window_to: '17:00', workdays_only: true, daily_tz: 'Europe/Helsinki' },
  { ...run, prompt: 'yes', triggers: ['post_has_keyword'], keyword: 'on', state: 'paused' },
  { ...run, prompt: 'ping', triggers: ['no_reply_after_human'], idle_min: 15, silent: true },
  { ...run, prompt: 'morning', triggers: ['daily_at'], daily_at: '09:00', daily_tz: 'UTC', daily_due_at: 'x' },
  { ...run, prompt: 'answer', triggers: ['after_agent_reply'] },
]
const file = (loops, version = 1) => `version: ${version}\nloops:\n${loops}`
const entries = async (text) => {
  const got = await loopsFromYaml(text)
  assert.equal(got.error, null)
  return got.entries
}
const reasons = (plan) => plan.skip.map((s) => s.reason)

describe('export', () => {
  it('writes the config only, in the list order, a long prompt as a block scalar', async () => {
    const text = await loopsToYaml(LOOPS)
    assert.match(text, /^version: 1\nloops:\n {2}- prompt: \|-\n {6}# Daily check\n\n {6}- read: the "log"\n {10}indented\n/)
    assert.doesNotMatch(text, /loop_id|task_id|set_by|set_at|HUM-1|fires|due_at|idle:|state/)
    const back = await entries(text)
    assert.deepEqual(back, LOOPS.map(loopConfig))
    assert.equal(back[0].prompt, PROMPT)
    assert.deepEqual(back[1], { prompt: 'yes', triggers: ['post_has_keyword'], keyword: 'on', paused: true })
  })
  it('names the file by channel and topic, never by a person', () => {
    const id = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
    assert.equal(loopsFileName('alerts', id), 'alerts-aaaaaaaa-loops.yaml')
    assert.equal(loopsFileName('dm:HUM-1@box', id), 'aaaaaaaa-loops.yaml')
    assert.equal(loopsFileName('../x', id), 'aaaaaaaa-loops.yaml')
    assert.equal(loopsFileName('alerts', ''), 'alerts-loops.yaml')
  })
})

describe('import: the check before any write', () => {
  it('a full export into an empty list adds every loop, in order, with the add route\'s body', async () => {
    const plan = planLoopImport(await entries(await loopsToYaml(LOOPS)))
    assert.deepEqual(plan.skip, [])
    assert.deepEqual(plan.add.map((a) => a.body.prompt), LOOPS.map((l) => l.prompt))
    assert.deepEqual(plan.add.map((a) => a.paused), [false, true, false, false, false])
    assert.deepEqual(plan.add[0].body, { prompt: PROMPT, triggers: ['every_n_minutes'], interval_min: 30, window_from: '08:00', window_to: '17:00', workdays_only: true, daily_tz: 'Europe/Helsinki' })
    assert.deepEqual(plan.add[4].body, { prompt: 'answer', triggers: ['after_agent_reply'] })
  })
  it('refuses a whole file: no YAML, a custom tag, another version, no loops', async () => {
    const why = async (text) => (await loopsFromYaml(text)).error?.[0]
    assert.equal(await why('version: 1\n  loops: ['), 'feed.loops_file.err_yaml')
    assert.equal(await why('version: 1\nloops: !!js/function "function(){}"'), 'feed.loops_file.err_yaml')
    assert.equal(await why(file('  - {prompt: a, triggers: [every_hour]}', 2)), 'feed.loops_file.err_version')
    assert.equal(await why('just text'), 'feed.loops_file.err_version')
    assert.equal(await why(''), 'feed.loops_file.err_version')
    assert.equal(await why('version: 1'), 'feed.loops_file.err_loops')
    assert.equal(await why('version: 1\nloops: []'), 'feed.loops_file.err_loops')
  })
  it('skips a loop with a bad field and says which, and keeps the good ones', async () => {
    const plan = planLoopImport(await entries(file([
      '  - {prompt: a, triggers: [every_n_minutes], interval_min: 4}',
      '  - {prompt: a, triggers: [every_n_minutes]}',
      '  - {prompt: a, triggers: [every_n_minutes], interval_min: "30"}',
      '  - {prompt: a, triggers: [every_hour], interval_min: 30}',
      '  - {prompt: a, triggers: [every_hour], loop_id: x}',
      '  - {prompt: a, triggers: [every_hour], constructor: x}',
      '  - {prompt: a, triggers: [no_such]}',
      '  - {prompt: a, triggers: [every_hour, after_agent_reply]}',
      '  - {prompt: "", triggers: [every_hour]}',
      '  - {prompt: a, triggers: [every_hour], window_from: "08:00"}',
      '  - {prompt: a, triggers: [daily_at], daily_at: 09:00, daily_tz: No/Where}',
      '  - just text',
      '  - {prompt: good, triggers: [daily_at], daily_at: 09:00}',
    ].join('\n'))))
    assert.deepEqual(reasons(plan), [
      ['feed.topic_loops.err_interval', {}],
      ['feed.topic_loops.err_interval', {}],
      ['feed.loops_file.reason_field', { field: 'interval_min' }],
      ['feed.loops_file.reason_field', { field: 'interval_min' }],
      ['feed.loops_file.reason_field', { field: 'loop_id' }],
      ['feed.loops_file.reason_field', { field: 'constructor' }],
      ['feed.loops_file.reason_field', { field: 'triggers' }],
      ['feed.topic_loops.err_trigger', {}],
      ['feed.topic_loops.err_prompt', {}],
      ['feed.topic_loops.err_window', {}],
      ['feed.topic_loops.err_daily_tz', {}],
      ['feed.loops_file.reason_field', { field: 'loops' }],
    ])
    assert.deepEqual(plan.add.map((a) => a.body), [{ prompt: 'good', triggers: ['daily_at'], daily_at: '09:00', daily_tz: 'UTC' }])
  })
  it('skips a duplicate of the list or of the file, on or paused', async () => {
    const twice = await entries(await loopsToYaml([LOOPS[2], LOOPS[4], { ...LOOPS[4], state: 'paused' }]))
    const plan = planLoopImport(twice, { existing: [LOOPS[2]] })
    assert.deepEqual(plan.add.map((a) => a.config.prompt), ['answer'])
    assert.deepEqual(reasons(plan), [['feed.loops_file.reason_duplicate', {}], ['feed.loops_file.reason_duplicate', {}]])
  })
  it('stops at the caller\'s limit; with none there is no ceiling', async () => {
    const all = await entries(await loopsToYaml(LOOPS))
    const plan = planLoopImport(all, { existing: [{ prompt: 'x', triggers: ['every_hour'] }], max: 3 })
    assert.equal(plan.add.length, 2)
    assert.deepEqual(reasons(plan), Array(3).fill(['feed.loops_file.reason_max', { max: 3 }]))
    const many = Array.from({ length: 150 }, (_, i) => ({ prompt: `p${i}`, triggers: ['every_hour'] }))
    assert.equal(planLoopImport(many).add.length, 150)
  })
})

describe('import: the run', () => {
  const plan = () => planLoopImport(LOOPS.map(loopConfig)).add
  it('adds one by one in order and pauses the paused one after its add', async () => {
    const calls = []
    const got = await runLoopImport(plan(), { addLoop: async (b) => { calls.push(['add', b.prompt]); return b.prompt }, pauseLoop: async (r) => { calls.push(['pause', r]) } })
    assert.deepEqual(got, { done: 5, failed: null, cause: null })
    assert.deepEqual(calls, [['add', PROMPT], ['add', 'yes'], ['pause', 'yes'], ['add', 'ping'], ['add', 'morning'], ['add', 'answer']])
  })
  it('stops at the first refusal and names it', async () => {
    const cause = new Error('no')
    let n = 0
    const got = await runLoopImport(plan(), { addLoop: async () => { if (++n === 3) throw cause }, pauseLoop: async () => {} })
    assert.equal(n, 3)
    assert.equal(got.done, 2)
    assert.equal(got.failed.config.prompt, 'ping')
    assert.equal(got.cause, cause)
  })
})

describe('shared with the channel loops (msg 48148cfd)', () => {
  it('the module and its two components name no topic or channel route', () => {
    for (const f of ['utils/loops-yaml.mjs', 'components/LoopsFileButtons.vue', 'components/LoopsImportPreview.vue']) {
      assert.doesNotMatch(readFileSync(new URL(`../../src/${f}`, import.meta.url), 'utf8'), /taskId|channelId|useSpoolApi|TopicLoop\(/, f)
    }
  })
})
