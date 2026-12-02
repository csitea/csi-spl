// Spec 179 row B6 (SPL-6969): pausing the agents of a discussion in the WUI.
// - mayPauseTopic is mayArchiveTopic on the opening card (3.1): it follows
//   me.topicArchivePolicy ('everyone', 'admins', 'starter').
// - the topic card menu: Pause agents / Resume agents (desktop), disabled with
//   feed.msg_menu.why.pause for a viewer the policy does not allow.
// - the client keeps each topic's pause from a list row, a topic read, the
//   route's answer and a live `topic_paused` frame; PUT pauses, DELETE resumes.
// - nothing is offered where the hub refuses whoever asks: the lobby task
//   itself (409 lobby_task) and an archived topic (409 topic_archived); the
//   mock refuses both as the hub does (R7 W1, W2).
// - the socket hands `topic_paused` to onTopic; every new key is in en.json.
// Run: node tests/unit/topic-pause.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { bindPauseFrames, mayPauseTopic, pauseErrorKey, pauseMenuItem, pauseOffered, pauseRefusal, PAUSE_WHY } from '../../src/utils/topic-pause.mjs'
import { mockSetTopicPaused } from '../../src/utils/spool-client-mock.mjs'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const TASK = '22222222-2222-4222-8222-222222222222'
const card = { msg_id: 'm1', task_id: TASK, is_parent: 1, channel: 'dev', from: 'HUM-1', from_box: 'box-wui' }
const me = (policy, role = 'member', tenantOwner = false) => ({ role, tenantOwner, topicArchivePolicy: policy })

describe('mayPauseTopic follows the archive setting on the opening card (3.1)', () => {
  it('everyone: any member, the starter or not', () => {
    assert.equal(mayPauseTopic(card, 'HUM-2', me('everyone')), true)
    assert.equal(mayPauseTopic(card, 'HUM-1', me('everyone')), true)
  })
  it('admins: the owner or an admin only, never the starter as such', () => {
    assert.equal(mayPauseTopic(card, 'HUM-1', me('admins')), false)
    assert.equal(mayPauseTopic(card, 'HUM-2', me('admins')), false)
    assert.equal(mayPauseTopic(card, 'HUM-2', me('admins', 'admin')), true)
    assert.equal(mayPauseTopic(card, 'HUM-2', me('admins', 'member', true)), true)
  })
  it('starter: the opening card\'s author, the owner or an admin', () => {
    assert.equal(mayPauseTopic(card, 'HUM-1', me('starter')), true)
    assert.equal(mayPauseTopic(card, 'HUM-2', me('starter')), false)
    assert.equal(mayPauseTopic(card, 'HUM-2', me('starter', 'admin')), true)
  })
  it('a reply or a pending echo is no topic card: nobody', () => {
    assert.equal(mayPauseTopic({ ...card, is_parent: 0 }, 'HUM-1', me('everyone')), false)
    assert.equal(mayPauseTopic({ ...card, pending: true }, 'HUM-1', me('everyone')), false)
  })
})

describe('the topic card menu entry', () => {
  it('Pause agents while live, Resume agents while paused, before Discussion loops', () => {
    const live = msgMenuItems({ loops: true, pause: { paused: false, allowed: true } }).map((i) => i.id)
    /* spec 186 7.1.9 (SPL-7064): Free up resources, Close lanes, Close and Discard sit between Pause and Discussion loops */
    assert.deepEqual(live.slice(live.indexOf('topic-pause'), live.indexOf('topic-loops') + 1), ['topic-pause', 'topic-free', 'topic-close-lanes', 'topic-close', 'topic-discard', 'topic-loops'], live.join(','))
    const held = msgMenuItems({ loops: true, pause: { paused: true, allowed: true } })
    const resume = held.find((i) => i.id === 'topic-resume')
    assert.deepEqual(resume, { id: 'topic-resume', icon: 'play', labelKey: 'topic.pause.resume_agents' })
  })
  it('a viewer the setting does not allow sees it disabled with the reason, never hidden', () => {
    const item = msgMenuItems({ pause: { paused: false, allowed: false } }).find((i) => i.id === 'topic-pause')
    assert.equal(item.disabled, true)
    assert.equal(item.hintKey, PAUSE_WHY)
    assert.deepEqual(pauseMenuItem(true, false), { id: 'topic-resume', icon: 'play', labelKey: 'topic.pause.resume_agents', disabled: true, hintKey: PAUSE_WHY })
  })
  it('not on the phone sheet (measured to fit whole), nor on a line without `pause`', () => {
    assert.equal(msgMenuItems({ touch: true, pause: { paused: false, allowed: true } }).some((i) => i.id.startsWith('topic-pa') || i.id === 'topic-resume'), false)
    assert.equal(msgMenuItems({}).some((i) => i.id === 'topic-pause'), false)
  })
})

describe('the hub\'s refusals name their reason', () => {
  it('not_allowed, topic_archived, lobby_task, anything else', () => {
    assert.equal(pauseErrorKey({ token: 'not_allowed' }), 'topic.pause.err.not_allowed')
    assert.equal(pauseErrorKey({ token: 'topic_archived' }), 'topic.pause.err.archived')
    assert.equal(pauseErrorKey({ token: 'lobby_task' }), 'topic.pause.err.lobby')
    assert.equal(pauseErrorKey(new Error('x')), 'topic.pause.err.failed')
    assert.equal(pauseErrorKey(null), 'topic.pause.err.failed')
  })
})

describe('nothing is offered where the hub refuses whoever asks (R7 W1, W2)', () => {
  const LOBBY = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  it('the lobby task itself: lobby_task, not offered', () => {
    assert.equal(pauseRefusal(LOBBY, LOBBY, ''), 'lobby_task')
    assert.equal(pauseOffered(LOBBY, LOBBY, ''), false)
  })
  it('an archived topic: topic_archived, not offered', () => {
    assert.equal(pauseRefusal(TASK, LOBBY, '2026-11-30T10:00:00Z'), 'topic_archived')
    assert.equal(pauseOffered(TASK, LOBBY, '2026-11-30T10:00:00Z'), false)
  })
  it('a live topic of #lobby or any channel is offered; no task id, nothing', () => {
    assert.equal(pauseRefusal(TASK, LOBBY, ''), '')
    assert.equal(pauseOffered(TASK, LOBBY, ''), true)
    assert.equal(pauseOffered(TASK, '', undefined), true)
    assert.equal(pauseOffered('', LOBBY, ''), false)
  })
  it('the mock refuses both with the hub\'s 409 token, and pauses a live topic', () => {
    const ARCH = '99999999-9999-4999-8999-999999999999'
    const state = { me: { id: 'HUM-1' }, messages: [{ msg_id: 'm1', task_id: TASK, is_parent: 1 }], archived: [{ msg_id: 'm9', task_id: ARCH, archived_at: '2026-11-30T10:00:00Z' }] }
    assert.throws(() => mockSetTopicPaused(state, LOBBY, true), (e) => e.status === 409 && e.token === 'lobby_task' && pauseErrorKey(e) === 'topic.pause.err.lobby')
    assert.throws(() => mockSetTopicPaused(state, ARCH, true), (e) => e.status === 409 && e.token === 'topic_archived')
    assert.equal(mockSetTopicPaused(state, TASK, true).paused, true)
  })
})

function stubFetch(routes) {
  const calls = []
  const fn = async (url, opts = {}) => {
    calls.push({ url: String(url), opts })
    const hit = routes.find(([p]) => p(String(url), opts))
    const [status, body] = hit ? hit[1] : [404, { error: 'not_found' }]
    return { ok: status >= 200 && status < 300, status, headers: { get: () => 'application/json' }, json: async () => body }
  }
  return { fn, calls }
}

const PAUSED = { task_id: TASK, paused: true, paused_at: '2026-11-16T08:55:32Z', paused_by: 'HUM-10', pause_reason: 'No need to stand by' }

describe('the client keeps each topic\'s pause (6.1)', () => {
  it('a topic read notes it; a frame-shaped answer without `paused` changes nothing', async () => {
    const { fn } = stubFetch([[(u) => u.includes(`/v1/view/topics/${TASK}`), [200, { task_id: TASK, messages: [], next: null, priority: 3, ...PAUSED }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false, base: 'http://hub.test' })
    assert.equal(c.topicPauseOf(TASK), undefined)
    await c.getTopic(TASK)
    assert.deepEqual(c.topicPauseOf(TASK), { by: 'HUM-10', at: '2026-11-16T08:55:32Z', reason: 'No need to stand by' })
    assert.equal(c.noteTopicPause(TASK, { task_id: TASK }), undefined)
    assert.equal(c.topicPauseOf(TASK)?.by, 'HUM-10')
  })
  it('a list row notes it, live rows too', async () => {
    const OTHER = '33333333-3333-4333-8333-333333333333'
    const { fn } = stubFetch([[(u) => u.includes('/v1/view/topics?'), [200, { topics: [
      { task_id: TASK, msg_id: 'a', priority: 2, ...PAUSED }, { task_id: OTHER, msg_id: 'b', priority: 3, paused: false },
    ], next: null }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false, base: 'http://hub.test' })
    const page = await c.listTopics({ channel: 'dev' })
    assert.equal(page.topics[0].priority, 2)
    assert.equal(c.topicPauseOf(TASK)?.reason, 'No need to stand by')
    assert.equal(c.topicPauseOf(OTHER), null)
  })
  it('a live `topic_paused` frame (resume) clears it and tells the listeners once per client', () => {
    const c = createSpoolClient({ fetchFn: async () => ({ ok: false, status: 404, headers: { get: () => '' }, json: async () => ({}) }), mock: false, base: 'http://hub.test' })
    c.noteTopicPause(TASK, PAUSED)
    const heard = []
    c.onTopicPause((id, p) => heard.push([id, p]))
    const subs = []
    const onTopic = (fn) => subs.push(fn)
    bindPauseFrames(c, onTopic)
    bindPauseFrames(c, onTopic)
    assert.equal(subs.length, 1, 'one frame binding per client')
    subs[0]({ type: 'topic_priority', task_id: TASK, priority: 1 })
    subs[0]({ type: 'topic_paused', task_id: TASK, paused: false, resumed_by: 'HUM-10', resumed_at: '2026-11-16T09:00:00Z' })
    assert.deepEqual(heard, [[TASK, null]])
    assert.equal(c.topicPauseOf(TASK), null)
  })
  it('setTopicPaused: PUT {} pauses, DELETE resumes, the answer is noted; refusals carry the token', async () => {
    const { fn, calls } = stubFetch([
      [(u, o) => o.method === 'PUT' && u.endsWith(`/v1/topics/${TASK}/pause`), [200, PAUSED]],
      [(u, o) => o.method === 'DELETE' && u.endsWith(`/v1/topics/${TASK}/pause`), [200, { task_id: TASK, paused: false }]],
    ])
    const c = createSpoolClient({ fetchFn: fn, mock: false, base: 'http://hub.test' })
    await c.setTopicPaused(TASK, true)
    assert.equal(calls[0].opts.method, 'PUT')
    assert.equal(calls[0].opts.body, '{}')
    assert.equal(c.topicPauseOf(TASK)?.by, 'HUM-10')
    await c.setTopicPaused(TASK, false)
    assert.equal(calls[1].opts.method, 'DELETE')
    assert.equal(c.topicPauseOf(TASK), null)
    const refused = stubFetch([[() => true, [403, { error: 'not_allowed', detail: 'x' }]]])
    const r = createSpoolClient({ fetchFn: refused.fn, mock: false, base: 'http://hub.test' })
    await assert.rejects(r.setTopicPaused(TASK, true), (e) => e.token === 'not_allowed')
    await assert.rejects(r.setTopicPaused('', true), (e) => e.token === 'bad_json')
  })
})

describe('the socket and the text', () => {
  it('live-ws lists `topic_paused` among the frames it hands to onTopic', () => {
    const src = readFileSync(join(WUI, 'src/utils/live-ws.mjs'), 'utf8')
    assert.match(src, /topicPaused: 'topic_paused'/)
    assert.match(src, /FRAMES\.topicPaused,?\s*\]\)/)
  })
  it('every key the pause draws is in en.json', () => {
    const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
    const p = en.topic.pause
    for (const k of ['badge', 'by_who', 'paused_by_at', 'reason', 'pause_agents', 'resume_agents', 'hint', 'notice', 'paused', 'resumed']) assert.equal(typeof p[k], 'string', k)
    for (const k of ['not_allowed', 'archived', 'lobby', 'failed']) assert.equal(typeof p.err[k], 'string', k)
    assert.equal(typeof en.feed.msg_menu.why.pause, 'string')
  })
})
