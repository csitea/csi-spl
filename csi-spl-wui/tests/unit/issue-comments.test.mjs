// Spec 212 row M4 part (b), SPL-9441: the issue's Discussion tab reads
// GET /v1/issues/{ref}/comments. The helpers (utils/issue-comments.mjs), the
// client call on the live hub (the mirror fields survive the view envelope)
// and the mock's answer (each msg_id once, oldest first, whole keys only).
// CONTROL: dedupeByMsgId returning its input fails "each msg_id once" and
// "a comment naming its own key is listed once".
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { dedupeByMsgId, mentionsIssueKey, mirrorFields } from '../../src/utils/issue-comments.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { createMockIssues } from '../../src/utils/issues.mjs'
import { mockIssueCommentFeed } from '../../src/utils/spool-client-mock.mjs'

const TASK = '00000000-0000-4000-8000-000000000001'
const OTHER = 'f5921200-0000-4000-8000-0000000000a1'

describe('issue-comments: the helpers', () => {
  it('each msg_id once, the first row kept', () => {
    const out = dedupeByMsgId([{ msg_id: 'a', n: 1 }, { msg_id: 'b' }, { msg_id: 'a', n: 2 }, { msg_id: '' }, null])
    assert.deepEqual(out, [{ msg_id: 'a', n: 1 }, { msg_id: 'b' }])
  })
  it('a mirrored row keeps its source, a native one gets nothing', () => {
    assert.deepEqual(mirrorFields({ mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' }),
      { mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' })
    assert.deepEqual(mirrorFields({ msg_id: 'x' }), {})
  })
  it('a key counts only whole', () => {
    for (const b of ['SPL-1', 'see SPL-1.', '(SPL-1)', 'x\nSPL-1 y']) assert.ok(mentionsIssueKey(b, 'SPL-1'), b)
    for (const b of ['SPL-12', 'XSPL-1', 'SPL-1a', 'spl1', '']) assert.ok(!mentionsIssueKey(b, 'SPL-1'), b)
  })
})

describe('issue-comments: the live client', () => {
  it('asks the comments route, keeps the mirror fields beside the envelope, each msg_id once', async () => {
    const urls = []
    const env = (id, task, body) => ({ env: { channel: 'lobby', from_box: 'b', msg: { v: 1, msg_id: id, task_id: task, from: 'HUM-1', body, ts: '2026-12-24T10:00:00Z' } }, received_at: '2026-12-24T10:00:00Z' })
    const fetchFn = async (url) => {
      urls.push(String(url))
      const body = { key: 'SPL-1', task_id: TASK, next: null, messages: [env('n1', TASK, 'own'), env('n1', TASK, 'own'), { ...env('m1', OTHER, 'see SPL-1'), mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' }] }
      return new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', fetchFn })
    const data = await c.getIssueComments('SPL-1', { limit: 50 })
    assert.ok(urls.some((u) => u.includes('/v1/issues/SPL-1/comments?limit=50')), urls.join())
    assert.deepEqual(data.messages.map((m) => [m.msg_id, Boolean(m.mirrored), m.source_channel || '']), [['n1', false, ''], ['m1', true, 'lobby']])
    assert.equal(data.messages[1].source_topic_title, 'Plan')
    assert.equal(data.messages[1].body, 'see SPL-1')
  })
})

describe('issue-comments: the mock answer', () => {
  const msg = (o) => ({ channel: 'lobby', from: 'HUM-1', is_parent: 0, parent_task_id: null, ...o })
  const state = () => ({
    messages: [
      msg({ msg_id: 'a', task_id: OTHER, is_parent: 1, body: 'Plan\nsee SPL-1', ts: '2020-01-01T10:00:00Z' }),
      msg({ msg_id: 'b', task_id: TASK, channel: 'issues', body: 'SPL-1', ts: '2020-01-01T11:00:00Z' }),
      msg({ msg_id: 'c', task_id: OTHER, parent_task_id: OTHER, body: 'only SPL-12', ts: '2020-01-01T12:00:00Z' }),
      msg({ msg_id: 'd', task_id: 'r1', parent_task_id: OTHER, body: 'SPL-1 too', ts: '2020-01-01T09:00:00Z' }),
    ],
  })
  const issue = { key: 'SPL-1', task_id: TASK }
  it('each msg_id once, oldest first, a key only whole', () => {
    const feed = mockIssueCommentFeed(state(), issue)
    assert.deepEqual(feed.messages.map((m) => m.msg_id), ['d', 'a', 'b'])
  })
  it('a comment naming its own key is listed once, as the issue\'s own', () => {
    const b = mockIssueCommentFeed(state(), issue).messages.filter((m) => m.msg_id === 'b')
    assert.equal(b.length, 1)
    assert.ok(!b[0].mirrored)
  })
  it('a mirror names its source topic, as the hub does', () => {
    const d = mockIssueCommentFeed(state(), issue).messages.find((m) => m.msg_id === 'd')
    assert.deepEqual([d.mirrored, d.source_task_id, d.source_channel, d.source_topic_title], [true, OTHER, 'lobby', 'SPL-1 too'])
  })
  it('the mock client answers getIssueComments for a seeded issue', async () => {
    const c = createSpoolClient({ mock: true })
    c.bindIssuesMock((me) => createMockIssues({ me }))
    const data = await c.getIssueComments('SPL-1')
    assert.equal(data.key, 'SPL-1')
    assert.equal(data.task_id, TASK)
    assert.ok(Array.isArray(data.messages))
  })
})
