import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { createSpoolClient, credentialsFor } from '../../src/utils/spool-client.mjs'

describe('spool-client mock', () => {
  it('lists default channels and catch-up of 50', async () => {
    const c = createSpoolClient({ mock: true })
    const channels = await c.listChannels()
    /* SPL-9232 (spec 039): #issues is a default channel too */
    assert.deepEqual(channels.map((x) => x.channel_id), ['lobby', 'alerts', 'issues', 'feedback'])
    const { messages: feed, next } = await c.listMessages({ channel: 'lobby', limit: 50 })
    assert.ok(feed.length >= 1)
    assert.equal(feed.every((m) => m.channel === 'lobby'), true)
    assert.equal(next, null)
  })

  it('a person\'s post is a note, an @mention included, and appends it', async () => {
    const c = createSpoolClient({ mock: true })
    const sent = await c.sendMessage({ channel: 'dev', text: '@GRK-03 ship it' })
    assert.equal(sent.kind, 'note', 'owner 2026-09-26: human posts are notes; the card badge re-types them')
    assert.equal(sent.to, 'GRK-03')
    assert.equal(sent.channel, 'dev')
    const { messages: feed } = await c.listMessages({ channel: 'dev' })
    assert.equal(feed.some((m) => m.msg_id === sent.msg_id), true)
  })

  it('creates a channel slug and lists it', async () => {
    const c = createSpoolClient({ mock: true })
    const row = await c.createChannel({ name: 'Feature Auth' })
    assert.equal(row.channel_id, 'feature-auth')
    const channels = await c.listChannels()
    assert.equal(channels.some((x) => x.channel_id === 'feature-auth'), true)
  })

  it('DM list is channel-null messages for that peer', async () => {
    const c = createSpoolClient({ mock: true })
    const { messages: dms } = await c.listMessages({ peer: 'GRK-03@box-a' })
    assert.ok(dms.length >= 1)
    assert.equal(dms.every((m) => !m.channel), true)
  })
})

const T1 = '33330000-0000-4000-8000-00000000a001'
const T2 = '33330000-0000-4000-8000-00000000a002'

/** routes: [predicate(url, opts), [status, body]] in order; first match wins. */
function stubFetch(routes) {
  const calls = []
  const fn = async (url, opts = {}) => {
    calls.push({ url, opts })
    const hit = routes.find(([p]) => p(url, opts))
    const [status, body] = hit ? hit[1] : [404, { error: 'not_found' }]
    return {
      ok: status >= 200 && status < 300,
      status,
      headers: { get: () => 'application/json' },
      json: async () => body,
    }
  }
  return { fn, calls }
}

const el = (cursor, received_at, msg, extra = {}) => ({ cursor, received_at, env: { from_box: 'box-a', to_box: 'box-wui', ...extra, msg: { v: 1, ...msg }, sig: 's' } })

describe('spool-client live A1 (005 FR-005, channels-v1 §5, 010 FR-009)', () => {
  it('channel feed hits /v1/view/topics?channel= and merges each topic oldest-first', async () => {
    const { fn, calls } = stubFetch([
      [(u) => u.startsWith('/v1/view/topics?'), [200, { topics: [{ task_id: T2, channel: 'lobby', first_ts: 'b', last_ts: 'b', subject: 'b' }, { task_id: T1, channel: 'lobby', first_ts: 'a', last_ts: 'a', subject: 'a' }], next: null }]],
      [(u) => u.startsWith(`/v1/view/topics/${T1}?`), [200, { task_id: T1, messages: [el('c2', '2026-09-19T00:00:02Z', { msg_id: 'm2', task_id: T1 }, { channel: 'lobby' }), el('c1', '2026-09-19T00:00:01Z', { msg_id: 'm1', task_id: T1 }, { channel: 'lobby' })], next: null }]],
      [(u) => u.startsWith(`/v1/view/topics/${T2}?`), [200, { task_id: T2, messages: [el('c3', '2026-09-19T00:00:03Z', { msg_id: 'm3', task_id: T2 }, { channel: 'lobby', parent_task_id: T1 })], next: null }]],
    ])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const { messages: feed, next } = await c.listMessages({ channel: 'lobby', limit: 50 })
    const q = new URL(calls[0].url, 'http://x').searchParams
    assert.equal(q.get('channel'), 'lobby')
    assert.equal(new URL(calls[1].url, 'http://x').searchParams.get('order'), 'desc')
    assert.deepEqual(feed.map((m) => m.msg_id), ['m1', 'm2', 'm3'])
    assert.equal(feed.every((m) => m.channel === 'lobby'), true)
    assert.equal(feed[2].parent_task_id, T1)
    assert.equal(next, null)
  })

  it('DM feed asks dm=true&peer=', async () => {
    const { fn, calls } = stubFetch([[(u) => u.startsWith('/v1/view/topics?'), [200, { topics: [], next: null }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    assert.deepEqual(await c.listMessages({ peer: 'CLE-07@box-a' }), { messages: [], next: null, totals: {}, delta: false, goneTasks: [], goneMsgs: [], sync: '' })
    const q = new URL(calls[0].url, 'http://x').searchParams
    assert.equal(q.get('dm'), 'true')
    assert.equal(q.get('peer'), 'CLE-07@box-a')
    assert.equal(q.get('channel'), null)
  })

  it('topic rows keep channel / parent_task_id', async () => {
    const { fn } = stubFetch([[(u) => u.startsWith('/v1/view/topics?'), [200, { topics: [{ task_id: T2, parent_task_id: T1, channel: 'tasks', first_ts: 'a', subject: 's' }], next: null }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const { topics } = await c.listTopics({ channel: 'tasks', roots: false })
    assert.equal(topics[0].channel, 'tasks')
    assert.equal(topics[0].parent_task_id, T1)
  })

  it('listChannels sends read=<ch>~<cursor> and keeps unread / last_cursor / retention_days', async () => {
    const { fn, calls } = stubFetch([[(u) => u.startsWith('/v1/view/channels'), [200, { channels: [{ channel: 'alerts', name: 'alerts', default: true, retention_days: 7, count: 4, unread: 2, last_ts: 't', last_cursor: 'c9', members: { agents: 3, boxes: 2, posters: 1 } }] }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const [row] = await c.listChannels({ read: { alerts: 'c5', lobby: 'c1', tasks: '' } })
    assert.deepEqual(new URL(calls[0].url, 'http://x').searchParams.getAll('read'), ['alerts~c5', 'lobby~c1'])
    assert.equal(row.unread, 2)
    assert.equal(row.last_cursor, 'c9')
    assert.equal(row.retention_days, 7)
    assert.deepEqual(row.members, { agents: 3, boxes: 2, posters: 1 })
  })

  it('P5-10: listChannels sends back the ETag it holds and a 304 returns the held rows', async () => {
    const rows = { channels: [{ channel: 'alerts', name: 'alerts', default: true, retention_days: 7, count: 4, unread: 2, last_ts: 't', last_cursor: 'c9' }] }
    const tag = 'W/"s1760000000000.abc"'
    const calls = []
    let answer = 200
    const fn = async (url, opts = {}) => {
      calls.push({ url, opts })
      const status = opts.headers['if-none-match'] === tag ? answer : 200
      return {
        ok: status >= 200 && status < 300,
        status,
        headers: { get: (h) => (h.toLowerCase() === 'etag' ? tag : 'application/json') },
        json: async () => (status === 304 ? assert.fail('a 304 has no body') : structuredClone(rows)),
      }
    }
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const first = await c.listChannels()
    assert.equal(calls[0].opts.headers['if-none-match'], undefined, 'a first read holds no tag')
    answer = 304
    const again = await c.listChannels()
    assert.equal(calls[1].opts.headers['if-none-match'], tag)
    assert.deepEqual(again, first)
    again[0].unread = 99
    assert.equal((await c.listChannels())[0].unread, 2, 'each 304 hands out its own copy')
    // Another read= mark set is another path: no tag of its own yet.
    await c.listChannels({ read: { alerts: 'c5' } })
    assert.equal(calls[3].opts.headers['if-none-match'], undefined)
    // Other views do not send it.
    await c.listTopics({ channel: 'alerts' }).catch(() => {})
    assert.equal(calls[4].opts.headers['if-none-match'], undefined)
  })

  it('P5-10: a non-ETag header value is never held or sent', async () => {
    const { fn, calls } = stubFetch([[(u) => u.startsWith('/v1/view/channels'), [200, { channels: [] }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    await c.listChannels()
    await c.listChannels()
    assert.equal(calls[1].opts.headers['if-none-match'], undefined)
  })

  it('createChannel POSTs JSON to /v1/channels', async () => {
    const { fn, calls } = stubFetch([[(u, o) => u === '/v1/channels' && o.method === 'POST', [201, { channel: 'feature-auth', name: 'Feature Auth', created_by: 'wui', created_at: 't', default: false }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const row = await c.createChannel({ name: 'Feature Auth' })
    assert.equal(calls[0].opts.headers['content-type'], 'application/json')
    assert.deepEqual(JSON.parse(calls[0].opts.body), { channel: 'feature-auth', name: 'Feature Auth' })
    assert.deepEqual(row, { channel_id: 'feature-auth', name: 'Feature Auth', created_by: 'wui', created_at: 't', default: false })
  })

  it('createChannel maps 409 channel_exists and 400 bad_channel', async () => {
    const { fn } = stubFetch([
      [(u, o) => o.body && JSON.parse(o.body).channel === 'lobby', [409, { error: 'channel_exists' }]],
      [(u) => u === '/v1/channels', [400, { error: 'bad_channel', detail: 'slug' }]],
    ])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    await assert.rejects(c.createChannel({ name: 'lobby' }), (e) => e.status === 409 && e.token === 'channel_exists' && /already exists/.test(e.message))
    await assert.rejects(c.createChannel({ name: 'x' }), (e) => e.status === 400 && e.token === 'bad_channel' && e.detail === 'slug')
  })

  it('live send goes through the injected socket sender with channel / parent_task_id', async () => {
    const frames = []
    const sender = async (f) => { frames.push(f); return { msg_id: 'm1', task_id: f.task_id, cursor: 'c1', received_at: 'r1' } }
    const { fn, calls } = stubFetch([])
    const c = createSpoolClient({ fetchFn: fn, mock: false, sender })
    const out = await c.sendMessage({ channel: 'tasks', text: '@GRK-03 ship it', parent_task_id: T1, from: 'HUM-1' })
    assert.equal(calls.length, 0)
    assert.equal(frames[0].channel, 'tasks')
    assert.equal(frames[0].parent_task_id, T1)
    assert.equal(frames[0].to, 'GRK-03')
    assert.equal(frames[0].kind, 'note')
    assert.equal(out.channel, 'tasks')
    assert.equal(out.cursor, 'c1')
    const dm = await c.sendMessage({ peer: 'CLE-07@box-a', text: 'hi', task_id: T2 })
    assert.equal('channel' in frames[1], false)
    assert.equal(frames[1].to, 'CLE-07')
    assert.equal(frames[1].task_id, T2)
    assert.equal(frames[1].to_box, 'box-a', 'a DM names its peer box (specs/058)')
    assert.equal('to_box' in frames[0], false, 'a channel post names no box')
    assert.equal(dm.channel, null)
    await c.sendMessage({ channel: 'lobby', text: 'ambient' })
    assert.equal('to' in frames[2], false)
  })

  it('live send without a socket fails with no_socket, not a fetch', async () => {
    const { fn, calls } = stubFetch([])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    await assert.rejects(c.sendMessage({ channel: 'lobby', text: 'x' }), (e) => e.token === 'no_socket')
    assert.equal(calls.length, 0)
  })

  it('credentials: omit by default, include for the session door', async () => {
    assert.equal(credentialsFor('off'), 'omit')
    assert.equal(credentialsFor('token'), 'omit')
    assert.equal(credentialsFor('session'), 'include')
    const { fn, calls } = stubFetch([[() => true, [200, { topics: [], next: null }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    await c.listTopics()
    assert.equal(calls[0].opts.credentials, 'omit')
    c.setDoor('session')
    assert.equal(c.credentials, 'include')
    await c.listTopics()
    assert.equal(calls[1].opts.credentials, 'include')
    const s = createSpoolClient({ fetchFn: fn, mock: false, door: 'session' })
    await s.listRoster()
    assert.equal(calls[2].opts.credentials, 'include')
  })

  it('a 401 keeps the hub error detail (door prompt, A3)', async () => {
    const { fn } = stubFetch([[() => true, [401, { error: 'view_door', detail: 'session required' }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    await assert.rejects(c.listTopics(), (e) => e.token === 'view_door' && e.detail === 'session required')
  })
})

/* Spec 150 row B7: the priority the hub serves (B3) rides the client's
   topic rows, the listMessages totals (row B6 sorts by them), the topic
   read, and the client's own memo the chooser reads; a set is one PUT. */
describe('spool-client topic priority (spec 150 B7)', () => {
  const rows = [{ task_id: T1, channel: 'lobby', first_ts: 'a', last_ts: 'a', subject: 'a', count: 2, priority: 1 }, { task_id: T2, channel: 'lobby', first_ts: 'b', last_ts: 'b', subject: 'b', count: 1 }]

  it('listTopics rows and listMessages totals carry the priority, only when the row has it', async () => {
    const { fn } = stubFetch([
      [(u) => u.startsWith('/v1/view/topics?'), [200, { topics: rows, next: null }]],
      [(u) => u.startsWith('/v1/view/topics/'), [200, { messages: [], next: null }]],
    ])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const { topics } = await c.listTopics({ channel: 'lobby' })
    assert.equal(topics[0].priority, 1)
    assert.equal('priority' in topics[1], false)
    const { totals } = await c.listMessages({ channel: 'lobby' })
    assert.deepEqual(totals[T1], { count: 2, last_ts: 'a', priority: 1 })
    assert.deepEqual(totals[T2], { count: 1, last_ts: 'b' })
    assert.equal(c.topicPriorityOf(T1), 1)
    assert.equal(c.topicPriorityOf(T2), undefined)
  })

  it('getTopic keeps the read priority and tells the listeners; outside 1..5 is ignored', async () => {
    const { fn } = stubFetch([[(u) => u.startsWith(`/v1/view/topics/${T1}?`), [200, { task_id: T1, messages: [], next: null, priority: 4 }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    const heard = []
    const off = c.onTopicPriority((id, p) => heard.push([id, p]))
    assert.equal((await c.getTopic(T1)).priority, 4)
    assert.equal(c.noteTopicPriority(T1, 6), undefined)
    assert.equal(c.noteTopicPriority(T1, '2'), 2)
    off()
    c.noteTopicPriority(T1, 5)
    assert.deepEqual(heard, [[T1, 4], [T1, 2]])
    assert.equal(c.topicPriorityOf(T1), 5)
  })

  it('setTopicPriority is PUT /v1/topics/{task_id}/priority {priority}', async () => {
    const { fn, calls } = stubFetch([[(u, o) => u === `/v1/topics/${T1}/priority` && o.method === 'PUT', [200, { task_id: T1, priority: 2, set_by: 'HUM-1', set_at: 'x' }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    assert.equal((await c.setTopicPriority(T1, 2)).priority, 2)
    assert.deepEqual(JSON.parse(calls[0].opts.body), { priority: 2 })
    assert.equal(c.topicPriorityOf(T1), 2)
  })

  it('a refused set rejects with the hub token and keeps the old value', async () => {
    const { fn } = stubFetch([[(u) => u.endsWith('/priority'), [403, { error: 'not_allowed' }]]])
    const c = createSpoolClient({ fetchFn: fn, mock: false })
    c.noteTopicPriority(T1, 3)
    await assert.rejects(c.setTopicPriority(T1, 1), (e) => e.status === 403)
    assert.equal(c.topicPriorityOf(T1), 3)
  })

  it('the socket client hands a topic_priority frame to onTopic (the chooser listens there)', async () => {
    const { createLiveClient } = await import('../../src/utils/live-ws.mjs')
    const sockets = []
    class FakeWS {
      constructor() { sockets.push(this) }
      send() {}
      close() { if (this.onclose) this.onclose({}) }
    }
    const heard = []
    const c = createLiveClient({ url: 'ws://x', WebSocketImpl: FakeWS, onTopic: (f) => heard.push(f) })
    c.connect()
    sockets[0].onopen({})
    sockets[0].onmessage({ data: JSON.stringify({ type: 'welcome' }) })
    sockets[0].onmessage({ data: JSON.stringify({ type: 'topic_priority', task_id: T1, priority: 2 }) })
    assert.deepEqual(heard.map((f) => [f.type, f.task_id, f.priority]), [['topic_priority', T1, 2]])
    c.close()
  })

  it('mock: a set shows on the topic read and the list row; 0 and 6 are refused', async () => {
    const c = createSpoolClient({ mock: true })
    const { topics } = await c.listTopics({ channel: 'lobby' })
    const id = topics[0].task_id
    assert.equal(topics[0].priority, 3, 'nobody set it: 3 (spec 150 D7)')
    await c.setTopicPriority(id, 1)
    assert.equal((await c.getTopic(id)).priority, 1)
    assert.equal((await c.listTopics({ channel: 'lobby' })).topics.find((t) => t.task_id === id).priority, 1)
    for (const bad of [0, 6]) await assert.rejects(c.setTopicPriority(id, bad), (e) => e.status === 400)
  })
})
