// SPL-9232 (spec 039, "The default #issues channel", hub SPL-9231): the
// opening row "<KEY> <title>" each issue topic shows as its first card, the
// two links, the rename frame, and the mock tenant's #issues reads.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  ISSUES_CHANNEL_ID, issueLocation, issueOpeningRow, issueOpeningText, issueTopicLocation,
  openingFromRead, renameOpenings, withOpening, withReadOpening,
} from '../../src/utils/issue-channel.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { createMockIssues } from '../../src/utils/issues.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'

const TASK = '00000000-0000-4000-8000-000000000001'

describe('issue-channel: the derived opening', () => {
  it('reads "<KEY> <title>" and is a topic root no one can edit', () => {
    assert.equal(issueOpeningText(' SPL-12 ', ' Fix it '), 'SPL-12 Fix it')
    const row = issueOpeningRow(TASK, { key: 'SPL-12', title: 'Fix it', from: 'c-001@box-a', ts: '2026-12-23T10:00:00Z' })
    assert.equal(row.msg_id, TASK)
    assert.equal(row.task_id, TASK)
    assert.equal(row.channel, ISSUES_CHANNEL_ID)
    assert.equal(row.body, 'SPL-12 Fix it')
    assert.equal(row.is_parent, 1)
    assert.equal(row.opening, true)
    assert.equal(row.issue_key, 'SPL-12')
    assert.equal(row.from, 'c-001')
    assert.equal(row.from_box, 'box-a')
  })

  it('comes from the hub read only when it carries an opening', () => {
    assert.equal(openingFromRead(TASK, { messages: [] }), null)
    const op = openingFromRead(TASK, { issue: { key: 'SPL-3', title: 'T', created_by: 'HUM-1', created_at: 'a' }, opening: { text: 'SPL-3 T', from: 'HUM-2', ts: 'b' } })
    assert.equal(op.body, 'SPL-3 T')
    assert.equal(op.from, 'HUM-2')
    assert.equal(op.ts, 'b')
  })

  it('goes first oldest-first, last newest-first, and only on the oldest page', () => {
    const op = issueOpeningRow(TASK, { key: 'SPL-1', title: 'x' })
    const c = { msg_id: 'c1', task_id: TASK }
    assert.deepEqual(withOpening({ messages: [c], next: null }, op).messages.map((m) => m.msg_id), [TASK, 'c1'])
    assert.deepEqual(withOpening({ messages: [c], next: null }, op, 'desc').messages.map((m) => m.msg_id), ['c1', TASK])
    assert.deepEqual(withOpening({ messages: [c], next: 'c1' }, op, 'desc').messages.map((m) => m.msg_id), ['c1'])
    const twice = withOpening(withOpening({ messages: [], next: null }, op), op)
    assert.equal(twice.messages.length, 1)
    /* an issue with no comment still opens (hub 9fa8d60c48: 200, messages []) */
    const empty = withReadOpening({ task_id: TASK, messages: [], next: null }, { issue: { key: 'SPL-1', title: 'x' }, opening: { text: 'SPL-1 x', from: 'HUM-1', ts: 't' } })
    assert.deepEqual(empty.messages.map((m) => m.body), ['SPL-1 x'])
  })

  it('links both ways: the issue and its topic', () => {
    assert.deepEqual(issueLocation('SPL-7'), { path: '/issues', query: { issue: 'SPL-7' } })
    assert.deepEqual(issueTopicLocation(TASK), { path: '/channel/issues', query: { topic: TASK } })
  })

  it('a rename frame changes only that issue\'s opening line', () => {
    const rows = [issueOpeningRow(TASK, { key: 'SPL-1', title: 'old' }), { msg_id: 'c1', task_id: TASK, body: 'old' }]
    const same = renameOpenings(rows, { type: 'issue', issue: { key: 'SPL-9', task_id: 'other', title: 'new' } })
    assert.equal(same, rows)
    const next = renameOpenings(rows, { type: 'issue', issue: { key: 'SPL-1', task_id: TASK, title: 'new' } })
    assert.equal(next[0].body, 'SPL-1 new')
    assert.equal(next[1].body, 'old')
  })
})

describe('issue-channel: the mock tenant (spool-client-mock.mjs)', () => {
  function client() {
    const c = createSpoolClient({ mock: true })
    c.bindIssuesMock((me) => createMockIssues({ me }))
    return c
  }

  it('lists one #issues topic per live issue, with its key and title', async () => {
    const c = client()
    const { topics } = await c.listTopics({ channel: 'issues' })
    assert.ok(topics.length >= 1)
    const t = topics.find((x) => x.task_id === TASK)
    assert.ok(t, 'SPL-1 has its topic')
    assert.equal(t.subject, 'SPL-1 random')
  })

  it('a topic read opens with the derived line, a comment follows it', async () => {
    const c = client()
    await c.sendMessage({ channel: 'issues', task_id: TASK, text: 'a comment', is_parent: 0 })
    const page = await c.getTopic(TASK)
    assert.equal(page.messages[0].opening, true)
    assert.equal(page.messages[0].body, 'SPL-1 random')
    assert.equal(page.messages[1].body, 'a comment')
    const feed = await c.listMessages({ channel: 'issues' })
    assert.ok(feed.messages.some((m) => m.opening && m.task_id === TASK))
  })

  it('keeps a reply that names the topic only as its parent, in the feed, the topic and the count', async () => {
    const c = client()
    const before = (await c.listTopics({ channel: 'issues' })).topics.find((t) => t.task_id === TASK).count
    const row = await c.sendMessage({ channel: 'issues', text: 'typed in the pane', parent_task_id: TASK, is_parent: 0 })
    assert.notEqual(row.task_id, TASK, 'control: the reply has its own task_id')
    assert.ok((await c.listMessages({ channel: 'issues' })).messages.some((m) => m.msg_id === row.msg_id), 'the feed poll keeps it')
    assert.ok((await c.getTopic(TASK)).messages.some((m) => m.msg_id === row.msg_id))
    assert.equal((await c.listTopics({ channel: 'issues' })).topics.find((t) => t.task_id === TASK).count, before + 1)
  })

  it('refuses to start a topic in #issues that is no issue\'s (409)', async () => {
    const c = client()
    await assert.rejects(c.sendMessage({ channel: 'issues', text: 'new topic' }), (e) => e.status === 409 && e.token === 'issue_topic_needs_issue')
  })
})

describe('the mock\'s frames to the browser\'s other tabs', () => {
  it('never hold back the writer\'s answer: create, update, edit, reaction and delete settle while the fan-out chunk is still loading', async () => {
    const book = createMockIssues({ me: 'HUM-1' })
    const row = { msg_id: 'm1', task_id: TASK, from: 'HUM-1', from_box: 'box-wui', body: 'a', reactions: [] }
    const state = { me: { id: 'HUM-1', box: 'box-wui' }, messages: [row] }
    let asked = 0
    const ctx = { mock: true, state, issuesMock: () => book, answers: () => { asked += 1; return new Promise(() => {}) } }
    const late = Symbol('late')
    const now = (p) => Promise.race([p, new Promise((res) => { setImmediate(() => res(late)) })])
    const made = await now(lazySpoolMethods.createIssue(ctx, { title: 'one', discussions: [book.list().default_discussion] }))
    assert.notEqual(made, late, 'create waited for the fan-out')
    assert.notEqual(await now(lazySpoolMethods.updateIssue(ctx, made.issue.key, { status: 'wip' })), late, 'update waited')
    assert.notEqual(await now(lazySpoolMethods.editMessage(ctx, 'm1', 'b')), late, 'edit waited')
    assert.notEqual(await now(lazySpoolMethods.setReaction(ctx, 'm1', '👍', 'add')), late, 'reaction waited')
    assert.notEqual(await now(lazySpoolMethods.deleteMessage(ctx, 'm1')), late, 'delete waited')
    assert.equal(asked, 5, 'each write still sends its frame')
  })
})

describe('the live #issues page read', () => {
  it('sends no per_topic on channel=issues (the hub answers it 400), and still does on another channel', async () => {
    const calls = []
    const fetchFn = async (url) => {
      calls.push(new URL(url).searchParams)
      return new Response(JSON.stringify({ topics: [], next: null }), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', fetchFn })
    await c.listMessages({ channel: 'issues', limit: 50 })
    await c.listMessages({ channel: 'issues', limit: 50, changedSince: 'cur' })
    await c.listMessages({ channel: 'feedback', limit: 50 })
    assert.deepEqual(calls.map((q) => [q.get('channel'), q.get('per_topic')]), [['issues', null], ['issues', null], ['feedback', '50']])
  })
})
